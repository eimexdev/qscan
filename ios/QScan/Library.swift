import Foundation
import Observation

/// `scan.json`: what the scan is. Always the last file sent.
struct Manifest: Codable, Equatable {
    var version = 1
    var id: String
    var name: String
    var created: String
    var device: String
    var photos: Int
    var triangles: Int
}

struct Scan: Identifiable, Equatable {
    var manifest: Manifest
    var shape: PlanShape
    var date: Date
    /// The computers it was sent to.
    var sentTo: [String] = []
    var id: String { manifest.id }
    var folder: URL { Library.scans.appending(path: id) }
}

/// The scans on this phone: one folder each, laid out just as they arrive on the Mac.
@MainActor @Observable
final class Library {
    nonisolated static let root = URL.documentsDirectory
    nonisolated static let scans = root.appending(path: "Scans")
    /// Scans in progress. Anything left here after a crash is recovered at the next launch.
    nonisolated static let drafts = root.appending(path: "Drafts")

    private(set) var scans: [Scan] = []

    init() {
        for d in [Self.scans, Self.drafts] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        recover()
        reload()
    }

    func reload() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.scans, includingPropertiesForKeys: nil)) ?? []
        scans = folders.compactMap(Self.read).sorted { $0.date > $1.date }
    }

    private static func read(_ folder: URL) -> Scan? {
        guard let manifest: Manifest = load(folder.appending(path: "scan.json")),
              let room: RoomFile = load(folder.appending(path: "room.json")) else { return nil }
        let date = (try? Date(manifest.created, strategy: .iso8601)) ?? .distantPast
        let sent = (try? String(contentsOf: folder.appending(path: ".sent"), encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        return Scan(manifest: manifest, shape: Core.drawing(room, tidy: true), date: date, sentTo: sent)
    }

    /// Moves a finished draft into the library.
    func adopt(_ draft: URL, _ manifest: Manifest) throws -> Scan? {
        try save(manifest, to: draft.appending(path: "scan.json"))
        let home = Self.scans.appending(path: manifest.id)
        try FileManager.default.moveItem(at: draft, to: home)
        reload()
        return scans.first { $0.id == manifest.id }
    }

    func rename(_ scan: Scan, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != scan.manifest.name else { return }
        var m = scan.manifest
        m.name = name
        try? save(m, to: scan.folder.appending(path: "scan.json"))
        reload()
    }

    /// Says what one thing in a scan is.
    func name(_ thing: String, in scan: Scan, _ name: String) {
        let file = scan.folder.appending(path: "room.json")
        guard var room: RoomFile = load(file), let i = room.objects.firstIndex(where: { $0.id == thing }) else { return }
        room.objects[i].name = name
        guard (try? save(room, to: file)) != nil, let s = scans.firstIndex(where: { $0.id == scan.id }) else { return }
        scans[s].shape = Core.drawing(room, tidy: true)
    }

    func delete(_ scan: Scan) {
        try? FileManager.default.removeItem(at: scan.folder)
        reload()
    }

    func markSent(_ scan: Scan, to computer: String) {
        guard let now = scans.first(where: { $0.id == scan.id })?.sentTo, !now.contains(computer) else { return }
        try? Data((now + [computer]).joined(separator: "\n").utf8).write(to: scan.folder.appending(path: ".sent"))
        reload()
    }

    /// Finishes scans that a crash cut short, from the last autosave.
    private func recover() {
        let left = (try? FileManager.default.contentsOfDirectory(at: Self.drafts, includingPropertiesForKeys: nil)) ?? []
        for d in left {
            if let room: RoomFile = load(d.appending(path: "room.json")), room.surfaces.contains(where: { $0.kind == "wall" }) {
                let photos: [PhotoRecord] = load(d.appending(path: "photos.json")) ?? []
                let created = (try? d.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
                let m = Manifest(id: d.lastPathComponent, name: "Recovered scan", created: created.formatted(.iso8601),
                                 device: deviceName(), photos: photos.count, triangles: 0)
                // If it can't be saved now, on a full phone say, it stays for the next try.
                _ = try? adopt(d, m)
                continue
            }
            try? FileManager.default.removeItem(at: d)
        }
    }
}

/// One photo and exactly where the camera was. Matches `photos.json`.
struct PhotoRecord: Codable, Equatable {
    var file: String
    var width: Int
    var height: Int
    var fx, fy, cx, cy: Double
    var transform: [Double]
}

func load<T: Decodable>(_ url: URL) -> T? {
    (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
}

func save(_ value: some Encodable, to url: URL) throws {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    try e.encode(value).write(to: url, options: .atomic)
}

func deviceName() -> String {
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
}
