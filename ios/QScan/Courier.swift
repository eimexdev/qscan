import Foundation
import IrohLib
import Observation
import Security
import UIKit

/// A computer this phone can send to, from the code `qscan pair` shows.
struct Computer: Codable, Equatable, Identifiable {
    var ticket: String
    var token: String
    var name: String

    init?(_ url: URL) {
        guard url.scheme == "qscan", url.host() == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func item(_ k: String) -> String? { items.first { $0.name == k }?.value }
        guard let t = item("t"), let k = item("k"), k.count == 64, (try? EndpointTicket.fromString(str: t)) != nil else { return nil }
        ticket = t
        token = k
        name = item("n") ?? "your computer"
    }

    /// The machine behind the code. It stays the same when that machine is paired again.
    var id: String { (try? EndpointTicket.fromString(str: ticket).endpointAddr().id().toBytes().base64EncodedString()) ?? ticket }

    // The pairing secrets live in the keychain, on this phone only.
    private static let slot: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "dev.eimex.qscan.computer"]

    static func saved() -> [Computer] {
        var out: CFTypeRef?
        let q = slot.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return [] }
        // Before there could be several, it was saved on its own.
        return (try? JSONDecoder().decode([Computer].self, from: d)) ?? (try? JSONDecoder().decode(Computer.self, from: d)).map { [$0] } ?? []
    }

    static func save(_ all: [Computer]) {
        SecItemDelete(slot as CFDictionary)
        guard !all.isEmpty, let d = try? JSONEncoder().encode(all) else { return }
        let q = slot.merging([kSecValueData: d, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        SecItemAdd(q as CFDictionary, nil)
    }
}

/// Sends scans to a paired computer when asked. A computer only listens while `qscan receive`
/// runs, so a scan sent early waits its turn for as long as the app is open.
@MainActor @Observable
final class Courier {
    struct Progress: Equatable {
        var scan: String
        var fraction: Double
        /// Nil until the connection settles; then whether it runs phone-to-Mac or through a relay.
        var direct: Bool?
        var sent = 0, total = 0
        /// Bytes a second, once there is something to go by.
        var speed: Double?
    }

    struct Job: Equatable { var scan: String; var to: Computer }

    private(set) var computers = Computer.saved()
    /// Scans the person has pressed Send on, one job each.
    private(set) var queue: [Job] = []
    /// Set only once the computer has answered and bytes are moving.
    private(set) var progress: Progress?
    /// Why the computer turned a scan down.
    private(set) var problem: String?

    private let library: Library
    private let namer: Namer
    private var work: Task<Void, Never>?

    init(_ library: Library, _ namer: Namer) {
        self.library = library
        self.namer = namer
    }

    /// Checks the code really reaches a computer before keeping it.
    func pair(_ c: Computer) async throws {
        try await Wire.hello(c)
        var c = c
        let id = c.id, name = c.name
        // Two machines can have the same name; the second becomes "MacBook Pro 2".
        let others = Set(computers.filter { $0.id != id }.map(\.name))
        var n = 2
        while others.contains(c.name) { c.name = "\(name) \(n)"; n += 1 }
        if let i = computers.firstIndex(where: { $0.id == id }) { computers[i] = c } else { computers.append(c) }
        Computer.save(computers)
        problem = nil
    }

    func unpair(_ c: Computer) {
        drop { $0.to.id == c.id }
        computers.removeAll { $0.id == c.id }
        Computer.save(computers)
        problem = nil
    }

    func send(_ scan: Scan, to c: Computer) {
        guard job(scan) == nil else { return }
        problem = nil
        queue.append(Job(scan: scan.id, to: c))
        run()
    }

    func cancel(_ scan: Scan) { drop { $0.scan == scan.id } }

    func job(_ scan: Scan) -> Job? { queue.first { $0.scan == scan.id } }

    private func drop(_ which: (Job) -> Bool) {
        let current = queue.first.map(which) ?? false
        queue.removeAll(where: which)
        if current { work?.cancel() }
    }

    private func run() {
        guard work == nil else { return }
        work = Task {
            while !Task.isCancelled, let job = queue.first {
                guard let scan = library.scans.first(where: { $0.id == job.scan }) else { queue.removeFirst(); continue }
                // Names go into the files being sent, so they have to be finished first.
                await namer.name(scan)
                guard queue.contains(job) else { continue }
                do {
                    try await push(scan, to: job.to)
                    library.markSent(scan, to: job.to.name)
                    queue.removeAll { $0 == job }
                } catch let e as WireError {
                    problem = e.message
                    queue.removeAll { $0 == job }
                } catch {
                    // Not listening yet, or the connection dropped. It picks up where it left off,
                    // after the others, which may be going to a computer that is listening.
                    if queue.first == job { queue.append(queue.removeFirst()) }
                    try? await Task.sleep(for: .seconds(1))
                }
                progress = nil
            }
            work = nil
            // Something may have been added while a cancelled one was winding down.
            if !queue.isEmpty { run() }
        }
    }

    private func push(_ scan: Scan, to computer: Computer) async throws {
        // Buys time to finish if the phone is locked or put away mid-transfer.
        var hold = UIBackgroundTaskIdentifier.invalid
        hold = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(hold); hold = .invalid }
        defer { if hold != .invalid { UIApplication.shared.endBackgroundTask(hold) } }
        try await Wire.push(scan.manifest, scan.folder, to: computer) { [weak self] now in
            Task { @MainActor in
                guard let self, self.queue.first?.scan == scan.id else { return }
                self.progress = now
            }
        }
    }
}

struct WireError: Error { var message: String }

/// The transfer itself: iroh connects by key, straight to the Mac when the networks allow it.
/// The protocol is described in `blood/receive.blood`.
enum Wire {
    // dumbpipe runs on the Mac end; this is its protocol name and opening greeting.
    private static let alpn = Data("DUMBPIPEV0".utf8)
    private static let greeting = Data("hello".utf8)
    private static let chunk = 256 * 1024

    /// What `Core.offer` listed.
    private struct Offer: Decodable {
        struct File: Decodable { var path: String; var size: Int }
        var files: [File]
    }

    private struct Answer: Decodable { var ok: Bool; var error: String?; var have: [Int]? }

    static func hello(_ c: Computer) async throws {
        guard let line = Core.offer(nil, token: c.token, device: deviceName()) else { throw WireError(message: "This code is damaged.") }
        try await talk(c, patience: 25) { _, send, recv in _ = try await ask(line, send, recv) }
    }

    static func push(_ m: Manifest, _ folder: URL, to c: Computer, report: @escaping @Sendable (Courier.Progress) -> Void) async throws {
        try await talk(c, patience: 8) { conn, send, recv in
            guard let line = Core.offer(folder, scan: m.id, token: c.token, device: m.device),
                  let files = try? JSONDecoder().decode(Offer.self, from: line).files else { throw WireError(message: "This scan is damaged and can't be sent.") }
            let a = try await ask(line, send, recv)
            guard let have = a.have, have.count == files.count else { throw WireError(message: "\(c.name) needs a newer qscan.") }
            let total = max(1, files.reduce(0) { $0 + $1.size })
            var done = have.reduce(0, +)
            let clock = ContinuousClock()
            var mark = clock.now, marked = done, speed: Double?
            func tell() {
                report(.init(scan: m.id, fraction: Double(done) / Double(total), direct: conn.paths().first { $0.isSelected }.map { !$0.isRelay },
                             sent: done, total: total, speed: speed))
            }
            tell()
            for (f, from) in zip(files, have) where from < f.size {
                let file = try FileHandle(forReadingFrom: folder.appending(path: f.path))
                defer { try? file.close() }
                try file.seek(toOffset: UInt64(from))
                while let part = try file.read(upToCount: chunk), !part.isEmpty {
                    try Task.checkCancellation()
                    try await send.writeAll(buf: part)
                    done += part.count
                    let gap = Double((clock.now - mark).components.seconds) + Double((clock.now - mark).components.attoseconds) / 1e18
                    guard gap >= 0.4 || done == total else { continue }
                    // Smoothed a little, so that the number can be read.
                    if gap >= 0.1 { let s = Double(done - marked) / gap; speed = speed.map { $0 * 0.5 + s * 0.5 } ?? s }
                    (mark, marked) = (clock.now, done)
                    tell()
                }
            }
            _ = try await answer(recv)
        }
    }

    private static func talk(_ c: Computer, patience: Double, _ body: @escaping @Sendable (Connection, SendStream, RecvStream) async throws -> Void) async throws {
        let address = try EndpointTicket.fromString(str: c.ticket).endpointAddr()
        let endpoint = try await Endpoint.bind(options: EndpointOptions())
        do {
            let conn = try await within(patience) { try await endpoint.connect(addr: address, alpn: alpn) }
            try Task.checkCancellation()
            let stream = try await conn.openBi()
            try await stream.send().writeAll(buf: greeting)
            try await body(conn, stream.send(), stream.recv())
            try? conn.close(errorCode: 0, reason: Data())
        } catch {
            try? await endpoint.close()
            throw error
        }
        try? await endpoint.close()
    }

    private static func ask(_ line: Data, _ send: SendStream, _ recv: RecvStream) async throws -> Answer {
        try await send.writeAll(buf: line)
        return try await answer(recv)
    }

    private static func answer(_ recv: RecvStream) async throws -> Answer {
        var line = Data()
        while !line.contains(10) {
            let part = try await within(90) { try await recv.read(sizeLimit: 65536) }
            guard !part.isEmpty, line.count < 1 << 20 else { throw URLError(.networkConnectionLost) }
            line += part
        }
        let a = try JSONDecoder().decode(Answer.self, from: line.prefix { $0 != 10 })
        if !a.ok { throw WireError(message: a.error ?? "The computer refused the scan.") }
        return a
    }

    private static func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: work)
            group.addTask { try await Task.sleep(for: .seconds(seconds)); throw URLError(.timedOut) }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }
}
