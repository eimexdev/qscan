import simd
import XCTest
@testable import QScan

final class GeometryTests: XCTestCase {
    // The arithmetic itself is tested in blood/phone_tests.blood; these check the way there and back.
    @MainActor func testPlanLiesSquareOnThePage() {
        let shape = Core.drawing(Demo.room(), tidy: true)
        XCTAssertEqual(shape.walls.count, 6)
        XCTAssertEqual(shape.doors.count, 1)
        XCTAssertEqual(shape.windows.count, 2)
        XCTAssertEqual(shape.things.count, 5)
        XCTAssertEqual(shape.area, 6 * 4.5 - 2.2 * 1.7, accuracy: 0.15)
        for w in shape.walls { XCTAssertLessThan(min(abs(w.a.x - w.b.x), abs(w.a.y - w.b.y)), 0.002) }
        // The phone standing at the bed's centre is drawn on the bed.
        let bed = simd_float4x4(list: Demo.room().objects[0].transform).position
        let live = Core.drawing(Demo.room(), tidy: false)
        XCTAssertEqual(live.place(bed).x, live.things[0].center.x, accuracy: 0.01)
        XCTAssertEqual(live.place(bed).y, live.things[0].center.y, accuracy: 0.01)
    }

    @MainActor func testEdgesReachTheScreen() {
        let edges = Core.edges(Demo.room())
        XCTAssertEqual(edges.count, (9 * 4 + 5 * 12) * 7)
        let lens = simd_float4x4([1, 0, 0, 0], [0, 1, 0, 0], [0, 0, -1, -1], [0, 0, -0.1, 0])
        let paths = Core.project(edges, view: matrix_identity_float4x4, lens: lens, size: CGSize(width: 200, height: 100))
        XCTAssertFalse(paths[Core.Kind.wall.rawValue].isEmpty)
        XCTAssertTrue(paths.allSatisfy { $0.boundingBox.width.isFinite })
        XCTAssertTrue(Core.edges(RoomFile(surfaces: [.init(id: "x", kind: "wall", size: [], transform: [], corners: [], confidence: "")])).isEmpty)
    }

    @MainActor func testMeshAndOfferComeFromTheSavedScan() throws {
        let scan = try XCTUnwrap(Demo.scan(into: Library()))
        defer { try? FileManager.default.removeItem(at: scan.folder) }
        let mesh = try XCTUnwrap(Core.geometry(scan.folder.appending(path: "mesh.ply")))
        XCTAssertEqual(mesh.elements[0].primitiveCount, scan.manifest.triangles)
        try Data("x".utf8).write(to: scan.folder.appending(path: ".sent"))

        struct Offer: Decodable { struct File: Decodable { var path: String; var size: Int }; var op: String; var files: [File] }
        let line = try XCTUnwrap(Core.offer(scan.folder, scan: scan.id, token: "t", device: "d"))
        XCTAssertEqual(line.last, 10)
        let offer = try JSONDecoder().decode(Offer.self, from: line)
        XCTAssertEqual(offer.op, "push")
        XCTAssertEqual(offer.files.map(\.path), ["mesh.ply", "photos.json", "room.json", "scan.json"])
        XCTAssertNil(Core.offer(scan.folder.appending(path: "nowhere"), scan: scan.id, token: "t", device: "d"))
    }

    @MainActor func testNamesReachThePlanAndTheFile() throws {
        let library = Library()
        let scan = try XCTUnwrap(Demo.scan(into: library))
        defer { library.delete(scan) }
        let shelf = try XCTUnwrap(scan.shape.things.last)
        XCTAssertEqual(shelf.label, "shelf")
        XCTAssertEqual(Core.looks(scan.folder).count, scan.shape.things.count)

        let room = try Data(contentsOf: scan.folder.appending(path: "room.json"))
        XCTAssertNil(Core.settle(room, 4, ["Bookcase"], left: 2))
        XCTAssertEqual(Core.settle(room, 4, ["Bookcase", "a tall bookshelf"], left: 1), "bookshelf")
        XCTAssertEqual(Core.settle(room, 4, ["cat"], left: 0), "shelf")

        library.name(try XCTUnwrap(Core.looks(scan.folder).last).id, in: scan, "TV stand")
        XCTAssertEqual(library.scans.first { $0.id == scan.id }?.shape.things.last?.label, "TV stand")
        XCTAssertEqual("TV stand".sentence, "TV stand")
        XCTAssertEqual("coffee table".sentence, "Coffee table")
    }

    func testPairingCodesAreChecked() {
        XCTAssertNil(Computer(URL(string: "https://example.com/pair?t=x&k=y")!))
        XCTAssertNil(Computer(URL(string: "qscan://pair?t=nonsense&k=\(String(repeating: "a", count: 64))")!))
    }
}
