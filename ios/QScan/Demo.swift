#if targetEnvironment(simulator)
import Foundation
import simd

/// A made-up studio flat, written with the same code a real scan uses.
@MainActor
enum Demo {
    static func scan(into library: Library) -> Scan? {
        let id = "demo-\(UUID().uuidString.prefix(6).lowercased())"
        let folder = Library.drafts.appending(path: id)
        let room = room()
        let (mesh, triangles) = mesh(room)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try save(room, to: folder.appending(path: "room.json"))
            try save([PhotoRecord](), to: folder.appending(path: "photos.json"))
            try mesh.write(to: folder.appending(path: "mesh.ply"))
            return try library.adopt(folder, Manifest(id: id, name: "Studio", created: Date.now.formatted(.iso8601), device: deviceName(), photos: 0, triangles: triangles))
        } catch { return nil }
    }

    private static let floorY = -1.35

    private static func at(_ x: Double, _ y: Double, _ z: Double, _ deg: Double) -> [Double] {
        // The whole room sits 14 degrees off the phone's axes, as real ones do.
        let spin = simd_float4x4(simd_quatf(angle: 14 * .pi / 180, axis: [0, 1, 0]))
        var m = simd_float4x4(simd_quatf(angle: Float(deg) * .pi / 180, axis: [0, 1, 0]))
        m.columns.3 = SIMD4(Float(x), Float(floorY + y), Float(z), 1)
        return (spin * m).list
    }

    static func room() -> RoomFile {
        func wall(_ id: String, _ w: Double, _ x: Double, _ z: Double, _ deg: Double) -> RoomFile.Surface {
            .init(id: id, kind: "wall", parent: nil, size: [w, 2.6, 0], transform: at(x, 1.3, z, deg), corners: [], confidence: "high", curve: nil)
        }
        func hole(_ id: String, _ kind: String, _ parent: String, _ w: Double, _ h: Double, _ x: Double, _ y: Double, _ z: Double, _ deg: Double) -> RoomFile.Surface {
            .init(id: id, kind: kind, parent: parent, size: [w, h, 0], transform: at(x, y, z, deg), corners: [], confidence: "high", curve: nil)
        }
        func thing(_ category: String, _ w: Double, _ h: Double, _ d: Double, _ x: Double, _ z: Double, _ deg: Double, _ a: [String] = []) -> RoomFile.Thing {
            .init(id: UUID().uuidString, category: category, size: [w, h, d], transform: at(x, h / 2, z, deg), confidence: "high", attributes: a)
        }
        // An L: 6 x 4.5 m with a 2.2 x 1.7 m bite out of one corner.
        var floor = hole("floor", "floor", "", 6, 4.5, 0, 0, 0, 0)
        floor.parent = nil
        floor.corners = [[-3, 0, -2.25], [3, 0, -2.25], [3, 0, 0.55], [0.8, 0, 0.55], [0.8, 0, 2.25], [-3, 0, 2.25]]
        return RoomFile(
            surfaces: [
                wall("a", 5.94, 0, -2.25, 0.6), wall("b", 2.8, 3, -0.85, 90), wall("c", 2.2, 1.9, 0.55, 0),
                wall("d", 1.66, 0.8, 1.4, 91), wall("e", 3.8, -1.1, 2.25, 0), wall("f", 4.46, -3, 0, 89.2),
                hole("g", "window", "a", 1.8, 1.3, -1.2, 1.55, -2.25, 0.6), hole("h", "window", "b", 1.1, 1.2, 3, 1.5, -0.9, 90),
                hole("i", "door", "e", 0.88, 2.05, -0.1, 1.025, 2.25, 0), floor,
            ],
            objects: [
                thing("bed", 1.6, 0.55, 2.05, -1.9, -1.15, 0), thing("table", 1.4, 0.74, 0.7, 2.2, -1.8, 1), thing("chair", 0.55, 0.9, 0.55, 2.1, -1.0, 170, ["swivel"]),
                thing("sofa", 1.9, 0.8, 0.88, -2.5, 1.2, 90), thing("storage", 1.2, 1.9, 0.4, 0.55, 1.5, 90, ["shelf"]),
            ],
            sections: [.init(label: "bedroom", center: [0, 0, 0])])
    }

    /// Each surface and object as a grid of triangles facing into the room.
    private static func mesh(_ room: RoomFile) -> (Data, Int) {
        var verts: [SIMD3<Float>] = [], faces: [(UInt32, UInt32, UInt32)] = []
        func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ d: SIMD3<Float>) {
            let n = 14, base = UInt32(verts.count), w = UInt32(n + 1)
            for i in 0...n { for j in 0...n { verts.append(a + (b - a) * Float(i) / Float(n) + (d - a) * Float(j) / Float(n)) } }
            for i in 0..<UInt32(n) { for j in 0..<UInt32(n) {
                let p = base + i * w + j
                faces += [(p, p + w, p + 1), (p + 1, p + w, p + w + 1)]
            } }
        }
        let middle = SIMD3<Float>(-0.6, Float(floorY) + 1.2, 0)
        for s in room.surfaces where s.kind == "wall" {
            let m = simd_float4x4(list: s.transform), w = Float(s.size[0] / 2), h = Float(s.size[1] / 2)
            let normal = m.columns.2
            let inward = dot(SIMD3(normal.x, normal.y, normal.z), middle - m.position) > 0
            let (l, r) = inward ? (-w, w) : (w, -w)
            quad(m.apply([l, -h, 0]), m.apply([r, -h, 0]), m.apply([l, h, 0]))
        }
        let f = simd_float4x4(list: room.surfaces.last!.transform)
        quad(f.apply([-3, 0, 0.55]), f.apply([3, 0, 0.55]), f.apply([-3, 0, -2.25]))
        quad(f.apply([-3, 0, 2.25]), f.apply([0.8, 0, 2.25]), f.apply([-3, 0, 0.55]))
        var out = Core.meshHeader(verts.count, faces.count)!
        for v in verts { for x in [v.x, v.y, v.z] { withUnsafeBytes(of: x) { out.append(contentsOf: $0) } } }
        for t in faces {
            out.append(3)
            for i in [t.0, t.1, t.2] { withUnsafeBytes(of: i) { out.append(contentsOf: $0) } }
            out.append(0)
        }
        return (out, faces.count)
    }
}
#endif
