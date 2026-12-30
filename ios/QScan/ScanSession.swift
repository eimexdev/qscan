import ARKit
import CoreImage
import Observation
import RoomPlan
import UIKit

/// One scan, from pressing record to a finished folder. Apple's RoomPlan finds the walls and
/// furniture; the LiDAR mesh and the photos are collected from the same AR session alongside it.
@MainActor @Observable
final class ScanSession {
    enum Phase: Equatable { case starting, scanning, finishing, done(Scan), failed(String) }

    private(set) var phase = Phase.starting
    private(set) var hint: String?
    private(set) var room = RoomFile()
    private(set) var shape = PlanShape()
    /// What `Core.project` draws over the camera.
    private(set) var edges: [Float] = []
    private(set) var here: CGPoint?
    private(set) var heading: Angle2?
    private(set) var photoCount = 0
    private(set) var started = Date.now
    /// Whether ARKit is building a mesh to show.
    private(set) var hasMesh = false

    let ar = ARSession()
    static var isSupported: Bool { RoomCaptureSession.isSupported }

    @ObservationIgnored private var capture: RoomCaptureSession?
    @ObservationIgnored private var relay: Relay?
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let id: String
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let camera: PhotoTaker
    @ObservationIgnored private var lastShape = Date.distantPast
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var meshTries = 0
    @ObservationIgnored private var lastMeshTry = Date.distantPast
    @ObservationIgnored private var mesh: [ARMeshAnchor] = []

    init(_ library: Library) {
        self.library = library
        let now = Date.now
        let stamp = now.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)",
            timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        id = "\(stamp)-\(UUID().uuidString.prefix(4).lowercased())"
        folder = Library.drafts.appending(path: id)
        try? FileManager.default.createDirectory(at: folder.appending(path: "photos"), withIntermediateDirectories: true)
        camera = PhotoTaker(folder)
    }

    func start() {
        guard capture == nil else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        let c = RoomCaptureSession(arSession: ar)
        let r = Relay(self)
        c.delegate = r
        relay = r
        capture = c
        started = .now
        c.run(configuration: RoomCaptureSession.Configuration())
    }

    func finish() {
        guard phase == .scanning || phase == .starting else { return }
        phase = .finishing
        hint = nil
        // Take the mesh before anything pauses the session that owns it.
        mesh = ar.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        capture?.stop(pauseARSession: true)
    }

    func cancel() {
        guard phase != .finishing else { return }
        relay?.owner = nil
        capture?.stop(pauseARSession: true)
        UIApplication.shared.isIdleTimerDisabled = false
        let folder = folder
        Task { await camera.settle(); await saving?.value; try? FileManager.default.removeItem(at: folder) }
    }

    /// Called for every displayed frame.
    func tick(_ frame: ARFrame) {
        guard phase == .scanning else { return }
        ensureMesh(frame)
        if case .normal = frame.camera.trackingState, camera.consider(frame) { photoCount = camera.count }
        let now = Date.now
        if now.timeIntervalSince(lastShape) > 0.15 {
            lastShape = now
            let t = frame.camera.transform
            here = shape.place(t.position)
            let ahead = shape.place(t.position - SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
            if let here { heading = Angle2(radians: atan2(ahead.y - here.y, ahead.x - here.x)) }
        }
        if now.timeIntervalSince(lastSave) > 5 {
            lastSave = now
            autosave()
        }
    }

    /// RoomPlan picks its own AR settings when it starts. Add the mesh to whatever it chose.
    private func ensureMesh(_ frame: ARFrame) {
        if !hasMesh { hasMesh = frame.anchors.contains { $0 is ARMeshAnchor } }
        guard !hasMesh, meshTries < 3, Date.now.timeIntervalSince(lastMeshTry) > 2 else { return }
        meshTries += 1
        lastMeshTry = .now
        guard ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification),
              let config = ar.configuration?.copy() as? ARWorldTrackingConfiguration,
              config.sceneReconstruction != .meshWithClassification else { return }
        config.sceneReconstruction = .meshWithClassification
        ar.run(config)
    }

    /// Keeps enough on disk that a crash or a dead battery costs seconds, not the scan.
    private func autosave() {
        let room = room, photos = camera.records, folder = folder, before = saving
        saving = Task.detached(priority: .utility) {
            await before?.value
            try? save(room, to: folder.appending(path: "room.json"))
            try? save(photos, to: folder.appending(path: "photos.json"))
        }
    }

    fileprivate func began() { if phase == .starting { phase = .scanning } }

    fileprivate func saw(_ found: Found) {
        guard phase == .scanning || phase == .starting else { return }
        room = found.room
        shape = found.shape
        edges = found.edges
    }

    fileprivate func advise(_ i: RoomCaptureSession.Instruction) {
        hint = switch i {
        case .moveCloseToWall: "Move closer to the wall"
        case .moveAwayFromWall: "Step back from the wall"
        case .slowDown: "Slow down a little"
        case .turnOnLight: "It's too dark here. Turn on a light"
        case .lowTexture: "Point at something with more detail"
        case .normal: nil
        @unknown default: nil
        }
    }

    fileprivate func ended(_ data: CapturedRoomData, _ error: Error?) {
        if phase != .finishing {
            // RoomPlan stopped by itself: too hot, too big, or tracking was lost for good.
            phase = .finishing
            mesh = ar.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        }
        ar.pause()
        UIApplication.shared.isIdleTimerDisabled = false
        Task { await build(data, error) }
    }

    private func build(_ data: CapturedRoomData, _ error: Error?) async {
        // The live room is already good; the final pass is better when it works.
        let final = try? await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
        if let final, !final.walls.isEmpty { room = RoomFile(final) }
        await camera.settle()
        // A late autosave would put an older room over the finished one.
        await saving?.value

        guard room.surfaces.contains(where: { $0.kind == "wall" }) else {
            try? FileManager.default.removeItem(at: folder)
            phase = .failed(error.map { "The scan stopped: \($0.localizedDescription)" } ?? "No walls were found. Walk around the room slowly, keeping the walls in view.")
            return
        }
        let room = room, photos = camera.records, folder = folder, mesh = mesh
        self.mesh = []
        do {
            let triangles = try await Task.detached(priority: .userInitiated) {
                try save(room, to: folder.appending(path: "room.json"))
                try save(photos, to: folder.appending(path: "photos.json"))
                if let final { try? final.export(to: folder.appending(path: "room.usdz"), exportOptions: .parametric) }
                guard let m = Core.mesh(mesh) else { return 0 }
                try m.data.write(to: folder.appending(path: "mesh.ply"))
                return m.triangles
            }.value
            let m = Manifest(id: id, name: Self.suggestedName(room), created: started.formatted(.iso8601), device: deviceName(),
                             photos: photos.count, triangles: triangles)
            guard let scan = try library.adopt(folder, m) else { throw CocoaError(.fileReadCorruptFile) }
            phase = .done(scan)
        } catch {
            phase = .failed("The scan couldn't be saved: \(error.localizedDescription)")
        }
    }

    /// "Bedroom" if RoomPlan recognised one, otherwise the time.
    private static func suggestedName(_ room: RoomFile) -> String {
        if let s = room.sections.first(where: { $0.label != "unidentified" }) { return s.label.capitalized }
        return "Scan at \(Date.now.formatted(date: .omitted, time: .shortened))"
    }
}

/// One update from RoomPlan, ready to show.
private struct Found {
    var room: RoomFile
    var shape: PlanShape
    var edges: [Float]

    init(_ room: RoomFile) {
        self.room = room
        shape = Core.drawing(room, tidy: false)
        edges = Core.edges(room)
    }
}

/// Radians on the page, so views need no ARKit.
struct Angle2: Equatable { var radians: Double }

/// RoomPlan calls back on its own queue; this hands everything to the main actor in order.
private final class Relay: RoomCaptureSessionDelegate, @unchecked Sendable {
    weak var owner: ScanSession?
    init(_ owner: ScanSession) { self.owner = owner }

    private func main(_ work: @escaping @MainActor (ScanSession) -> Void) {
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { if let owner { work(owner) } }
        }
    }

    func captureSession(_ session: RoomCaptureSession, didStartWith configuration: RoomCaptureSession.Configuration) { main { $0.began() } }
    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        // Worked out here, on RoomPlan's queue, to keep the camera smooth.
        let found = Found(RoomFile(room))
        main { $0.saw(found) }
    }
    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) { main { $0.advise(instruction) } }
    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: (any Error)?) { main { $0.ended(data, error) } }
}

/// Takes a sharp photo each time the phone has moved far enough to see something new.
@MainActor
final class PhotoTaker {
    private(set) var records: [PhotoRecord] = []
    private(set) var count = 0
    private let folder: URL
    private let queue = DispatchQueue(label: "photos", qos: .utility)
    private let context = CIContext()
    private var last: simd_float4x4?
    private var previous: (at: TimeInterval, pose: simd_float4x4)?
    private var busy = false
    static let limit = 240

    init(_ folder: URL) { self.folder = folder }

    /// Starts a photo if this frame is worth one. Returns whether it did.
    func consider(_ frame: ARFrame) -> Bool {
        let pose = frame.camera.transform
        let before = previous
        previous = (frame.timestamp, pose)
        guard !busy, count < Self.limit, let before,
              Core.photoDue(pose, before: before.pose, last: last, seconds: frame.timestamp - before.at) else { return false }

        last = pose
        busy = true
        count += 1
        let file = "photos/\(String(format: "%03d", count)).jpg"
        let shot = Core.upright(file, frame.camera, width: 1080)
        let image = CIImage(cvPixelBuffer: frame.capturedImage).oriented(.right)
        let url = folder.appending(path: file)
        queue.async { [context] in
            let scale = CGFloat(shot.width) / image.extent.width
            let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let quality = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.78]
            let ok = (try? context.writeJPEGRepresentation(of: small, to: url, colorSpace: space, options: quality)) != nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if ok { self.records.append(shot) }
                    self.busy = false
                }
            }
        }
        return true
    }

    /// Waits for the photo being written, if any.
    func settle() async {
        while busy { try? await Task.sleep(for: .milliseconds(20)) }
    }
}
