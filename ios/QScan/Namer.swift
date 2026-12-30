import FoundationModels
import ImageIO
import Observation
import UIKit

/// What `Core.looks` says about one thing: the question to ask, and the parts of photos that show it best.
struct Look: Decodable {
    struct View: Decodable { var file: String; var x, y, width, height: Double }
    var id: String
    var ask: String
    var views: [View]
}

extension Look.View {
    /// This part of the photo, no bigger than `side` either way.
    nonisolated func picture(in folder: URL, side: Double) -> CGImage? {
        guard let file = CGImageSourceCreateWithURL(folder.appending(path: file) as CFURL, nil),
              let whole = CGImageSourceCreateImageAtIndex(file, 0, nil),
              let part = whole.cropping(to: CGRect(x: x, y: y, width: width, height: height)) else { return nil }
        let k = min(1, side / Double(max(part.width, part.height)))
        guard let page = CGContext(data: nil, width: Int(Double(part.width) * k), height: Int(Double(part.height) * k), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        page.interpolationQuality = .high
        page.draw(part, in: CGRect(x: 0, y: 0, width: page.width, height: page.height))
        return page.makeImage()
    }
}

/// Finds out what the things in a scan are, by showing their photos to the language model built into
/// the phone. Nothing leaves the phone. `blood/naming.blood` picks the photos and weighs the answers.
@MainActor @Observable
final class Namer {
    /// The scans being worked on.
    private(set) var busy: Set<String> = []

    private let library: Library
    @ObservationIgnored private var work: [String: Task<Void, Never>] = [:]

    init(_ library: Library) { self.library = library }

    /// Why nothing can be named by sight, when the person can do something about it.
    static var obstacle: String? {
        switch SystemLanguageModel.default.availability {
        case .unavailable(.appleIntelligenceNotEnabled): "Turn on Apple Intelligence in Settings and qScan can tell a dresser from a bookshelf."
        case .unavailable(.modelNotReady): "Apple Intelligence is still downloading. After that, qScan can tell a dresser from a bookshelf."
        default: nil
        }
    }

    /// Names whatever in the scan has no name yet, and returns when it is done. Each scan is tried
    /// once per launch; anyone else who asks waits for the same answer.
    func name(_ scan: Scan) async {
        guard #available(iOS 27.0, *), SystemLanguageModel.default.isAvailable else { return }
        let task = work[scan.id] ?? Task { await run(scan) }
        work[scan.id] = task
        await task.value
    }

    @available(iOS 27.0, *)
    private func run(_ scan: Scan) async {
        let folder = scan.folder
        guard let room = try? Data(contentsOf: folder.appending(path: "room.json")) else { return }
        let looks = await Task.detached { Core.looks(folder) }.value
        guard looks.contains(where: { !$0.ask.isEmpty }) else { return }
        busy.insert(scan.id)
        defer { busy.remove(scan.id) }
        for (i, look) in looks.enumerated() where !look.ask.isEmpty {
            if let name = await Self.identify(look, i, room, folder) { library.name(look.id, in: scan, name) }
        }
    }

    /// Asks about one photo after another until the answer is settled. Nil if the model never answered.
    @available(iOS 27.0, *)
    private nonisolated static func identify(_ look: Look, _ index: Int, _ room: Data, _ folder: URL) async -> String? {
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        var answers: [String] = []
        for (n, view) in look.views.enumerated() {
            if let picture = view.picture(in: folder, side: 768) {
                // A fresh session each time, so that one answer can't sway the next.
                let session = LanguageModelSession(model: model, instructions: "You name furniture for a floor plan.")
                let reply = try? await session.respond(options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 20)) {
                    look.ask
                    Attachment(picture)
                }
                if let reply { answers.append(reply.content.replacingOccurrences(of: "\n", with: " ")) }
            }
            let rest = look.views.count - n - 1
            if !answers.isEmpty, let name = Core.settle(room, index, answers, left: rest) { return name }
        }
        return nil
    }
}
