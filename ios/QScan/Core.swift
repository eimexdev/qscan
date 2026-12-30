import ARKit
import SceneKit

/// The app's side of `blood/phone.blood`, which does the working-out with the same code as the Mac.
enum Core {
    /// Calls something that writes text into a buffer, making room if it needs more.
    private static func text(_ call: (UnsafeMutablePointer<UInt8>, Int) -> Int64) -> Data? {
        _ = blood_thread_enter()
        var size = 1 << 18
        while true {
            var out = Data(count: size)
            let n = Int(out.withUnsafeMutableBytes { call($0.baseAddress!.assumingMemoryBound(to: UInt8.self), size) })
            if n <= 0 { return nil }
            if n <= size { return out.prefix(n) }
            size = n
        }
    }

    private static func json(_ room: RoomFile) -> [UInt8] { (try? [UInt8](JSONEncoder().encode(room))) ?? [] }

    /// The floor plan of a room, squared up like `qscan clean` does when `tidy`.
    static func drawing(_ room: RoomFile, tidy: Bool) -> PlanShape {
        let room = json(room)
        let out = text { qscan_drawing(room, room.count, tidy ? 1 : 0, $0, $1) }
        return out.flatMap { try? JSONDecoder().decode(PlanShape.self, from: $0) } ?? PlanShape()
    }

    // MARK: Outlines over the camera

    enum Kind: Int { case wall, door, window, thing }

    /// The edges of everything found, for `project`.
    static func edges(_ room: RoomFile) -> [Float] {
        _ = blood_thread_enter()
        let room = json(room)
        var out = [Float](repeating: 0, count: 4096)
        while true {
            let n = Int(qscan_edges(room, room.count, &out, out.count))
            if n <= 0 { return [] }
            if n <= out.count { return Array(out.prefix(n)) }
            out = [Float](repeating: 0, count: n)
        }
    }

    /// Where those edges fall on screen, as one path for each kind.
    static func project(_ edges: [Float], view: simd_float4x4, lens: simd_float4x4, size: CGSize) -> [CGPath] {
        _ = blood_thread_enter()
        let view = view.floats, lens = lens.floats
        var out = [Float](repeating: 0, count: edges.count / 7 * 5)
        let n = Int(qscan_project(edges, edges.count, view, 16, lens, 16, size.width, size.height, &out, out.count))
        let paths = (0..<4).map { _ in CGMutablePath() }
        for i in stride(from: 0, to: n, by: 5) {
            let p = paths[Int(out[i])]
            p.move(to: CGPoint(x: CGFloat(out[i + 1]), y: CGFloat(out[i + 2])))
            p.addLine(to: CGPoint(x: CGFloat(out[i + 3]), y: CGFloat(out[i + 4])))
        }
        return paths
    }

    // MARK: What things are

    /// What to ask about each thing in a saved scan, in the order they are in `room.json`.
    static func looks(_ folder: URL) -> [Look] {
        guard let room = try? [UInt8](Data(contentsOf: folder.appending(path: "room.json"))),
              let photos = try? [UInt8](Data(contentsOf: folder.appending(path: "photos.json"))) else { return [] }
        let out = text { qscan_looks(room, room.count, photos, photos.count, $0, $1) }
        return out.flatMap { try? JSONDecoder().decode([Look].self, from: $0) } ?? []
    }

    /// The name of thing `index` once the answers settle it, whatever the `left` photos would say.
    static func settle(_ room: Data, _ index: Int, _ answers: [String], left: Int) -> String? {
        let room = [UInt8](room), said = [UInt8](answers.joined(separator: "\n").utf8)
        return text { qscan_settle(room, room.count, UInt64(index), said, said.count, UInt64(left), $0, $1) }.map { String(decoding: $0, as: UTF8.self) }
    }

    // MARK: Photos

    static func photoDue(_ pose: simd_float4x4, before: simd_float4x4, last: simd_float4x4?, seconds: Double) -> Bool {
        _ = blood_thread_enter()
        let last = last?.floats ?? []
        return qscan_photo_due(pose.floats, 16, before.floats, 16, last, last.count, seconds)
    }

    /// The camera's numbers for a photo turned upright and saved `width` pixels wide.
    static func upright(_ file: String, _ camera: ARCamera, width: Int) -> PhotoRecord {
        _ = blood_thread_enter()
        let k = [camera.intrinsics.columns.0, camera.intrinsics.columns.1, camera.intrinsics.columns.2].flatMap { [$0.x, $0.y, $0.z] }
        var o = [Double](repeating: 0, count: 21)
        qscan_upright(k, 9, camera.imageResolution.width, camera.imageResolution.height, camera.transform.floats, 16, Double(width), &o, o.count)
        return PhotoRecord(file: file, width: width, height: Int(o[4]), fx: o[0], fy: o[1], cx: o[2], cy: o[3], transform: Array(o[5...]))
    }

    // MARK: The mesh

    /// `mesh.ply` and its triangle count, or nil when ARKit has built no mesh.
    static func mesh(_ anchors: [ARMeshAnchor]) -> (data: Data, triangles: Int)? {
        _ = blood_thread_enter()
        // Both layouts are fixed in practice; skip a piece rather than misread it.
        let pieces = anchors.filter { $0.geometry.vertices.format == .float3 && $0.geometry.faces.bytesPerIndex == 4 && $0.geometry.faces.indexCountPerPrimitive == 3 }
        let nv = pieces.reduce(0) { $0 + $1.geometry.vertices.count }, nf = pieces.reduce(0) { $0 + $1.geometry.faces.count }
        guard nf > 0, let head = meshHeader(nv, nf) else { return nil }
        var points = Data(count: nv * 12), faces = Data(count: nf * 14)
        var v = 0, f = 0
        for a in pieces {
            let g = a.geometry, pose = a.transform.floats
            let kinds = g.classification
            let ok = points.withUnsafeMutableBytes { p in
                faces.withUnsafeMutableBytes { t in
                    qscan_mesh_piece(
                        pose, 16,
                        (g.vertices.buffer.contents() + g.vertices.offset).assumingMemoryBound(to: UInt8.self), g.vertices.stride * g.vertices.count, UInt64(g.vertices.stride),
                        g.faces.buffer.contents().assumingMemoryBound(to: UInt32.self), g.faces.count * 3,
                        kinds.map { ($0.buffer.contents() + $0.offset).assumingMemoryBound(to: UInt8.self) }, kinds.map { $0.stride * $0.count } ?? 0, UInt64(kinds?.stride ?? 0),
                        UInt32(v),
                        (p.baseAddress! + v * 12).assumingMemoryBound(to: UInt8.self), g.vertices.count * 12,
                        (t.baseAddress! + f * 14).assumingMemoryBound(to: UInt8.self), g.faces.count * 14)
                }
            }
            guard ok else { return nil }
            v += g.vertices.count
            f += g.faces.count
        }
        return (head + points + faces, nf)
    }

    static func meshHeader(_ points: Int, _ faces: Int) -> Data? {
        text { qscan_mesh_header(UInt64(points), UInt64(faces), $0, $1) }
    }

    /// Reads `mesh.ply` for the 3D view.
    static func geometry(_ url: URL) -> SCNGeometry? {
        guard let file = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        _ = blood_thread_enter()
        return file.withUnsafeBytes { raw -> SCNGeometry? in
            let ply = raw.bindMemory(to: UInt8.self)
            var counts: [UInt64] = [0, 0]
            var points: [Float] = [], normals: [Float] = [], index: [UInt32] = []
            guard qscan_mesh_read(ply.baseAddress, ply.count, &counts, 2, nil, 0, nil, 0, nil, 0), counts[1] > 0 else { return nil }
            points = .init(repeating: 0, count: Int(counts[0]) * 3)
            normals = points
            index = .init(repeating: 0, count: Int(counts[1]) * 3)
            guard qscan_mesh_read(ply.baseAddress, ply.count, &counts, 2, &points, points.count, &normals, normals.count, &index, index.count) else { return nil }
            func source(_ d: [Float], _ s: SCNGeometrySource.Semantic) -> SCNGeometrySource {
                SCNGeometrySource(data: d.withUnsafeBytes { Data($0) }, semantic: s, vectorCount: d.count / 3, usesFloatComponents: true,
                                  componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
            }
            return SCNGeometry(sources: [source(points, .vertex), source(normals, .normal)],
                               elements: [SCNGeometryElement(indices: index, primitiveType: .triangles)])
        }
    }

    // MARK: Sending

    /// The line that opens a transfer of the scan in `folder`, or only says hello without one.
    static func offer(_ folder: URL?, scan: String = "", token: String, device: String) -> Data? {
        let f = Array((folder?.path(percentEncoded: false) ?? "").utf8), s = Array(scan.utf8), t = Array(token.utf8), d = Array(device.utf8)
        return text { qscan_offer(f, f.count, s, s.count, t, t.count, d, d.count, $0, $1) }
    }
}

extension simd_float4x4 {
    /// Sixteen numbers, column by column.
    var floats: [Float] { [columns.0, columns.1, columns.2, columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] } }
}
