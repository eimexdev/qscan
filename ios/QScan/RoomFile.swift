import RoomPlan
import simd

/// `room.json`: what was detected, in ARKit world space (metres, Y up). The Mac turns this into a plan.
struct RoomFile: Codable, Equatable {
    struct Curve: Codable, Equatable { var cx, cy, radius, start, end: Double }

    struct Surface: Codable, Equatable {
        var id: String
        var kind: String
        var parent: String?
        var size: [Double]
        var transform: [Double]
        var corners: [[Double]]
        var confidence: String
        var curve: Curve?
    }

    struct Thing: Codable, Equatable {
        var id: String
        var category: String
        var size: [Double]
        var transform: [Double]
        var confidence: String
        var attributes: [String]
        /// What it turned out to be, from the photos. Nil until someone has looked.
        var name: String?
    }

    struct Section: Codable, Equatable { var label: String; var center: [Double] }

    var version = 1
    var surfaces: [Surface] = []
    var objects: [Thing] = []
    var sections: [Section] = []
}

extension RoomFile {
    init(_ room: CapturedRoom) {
        let all = room.walls + room.doors + room.windows + room.openings + room.floors
        surfaces = all.map(Surface.init)
        objects = room.objects.map(Thing.init)
        sections = room.sections.map { Section(label: words($0.label.rawValue), center: $0.center.list) }
    }
}

extension RoomFile.Surface {
    init(_ s: CapturedRoom.Surface) {
        let kind = switch s.category {
        case .wall: "wall"
        case .door: "door"
        case .window: "window"
        case .opening: "opening"
        case .floor: "floor"
        @unknown default: "other"
        }
        let curve = s.curve.map {
            RoomFile.Curve(
                cx: Double($0.center.x), cy: Double($0.center.y), radius: Double($0.radius),
                start: $0.startAngle.converted(to: .radians).value, end: $0.endAngle.converted(to: .radians).value)
        }
        self.init(
            id: s.identifier.uuidString, kind: kind, parent: s.parentIdentifier?.uuidString,
            size: s.dimensions.list, transform: s.transform.list, corners: s.polygonCorners.map(\.list),
            confidence: word(for: s.confidence), curve: curve)
    }
}

extension RoomFile.Thing {
    init(_ o: CapturedRoom.Object) {
        self.init(
            id: o.identifier.uuidString, category: word(for: o.category), size: o.dimensions.list,
            transform: o.transform.list, confidence: word(for: o.confidence),
            attributes: o.attributes.map { words($0.rawValue) })
    }
}

private func word(for c: CapturedRoom.Confidence) -> String {
    switch c {
    case .high: "high"
    case .medium: "medium"
    case .low: "low"
    @unknown default: "low"
    }
}

private func word(for c: CapturedRoom.Object.Category) -> String {
    switch c {
    case .storage: "storage"
    case .refrigerator: "refrigerator"
    case .stove: "stove"
    case .bed: "bed"
    case .sink: "sink"
    case .washerDryer: "washer"
    case .toilet: "toilet"
    case .bathtub: "bathtub"
    case .oven: "oven"
    case .dishwasher: "dishwasher"
    case .table: "table"
    case .sofa: "sofa"
    case .chair: "chair"
    case .fireplace: "fireplace"
    case .television: "television"
    case .stairs: "stairs"
    @unknown default: "object"
    }
}

/// "livingRoom" to "living room".
func words(_ camel: String) -> String {
    camel.reduce(into: "") { out, c in
        if c.isUppercase { out += " " + c.lowercased() } else { out.append(c) }
    }
}

extension SIMD3<Float> {
    var list: [Double] { [Double(x), Double(y), Double(z)] }
}

extension simd_float4x4 {
    /// Sixteen numbers, column by column.
    var list: [Double] { [columns.0, columns.1, columns.2, columns.3].flatMap { [Double($0.x), Double($0.y), Double($0.z), Double($0.w)] } }

    init(list m: [Double]) {
        let f = m.map(Float.init)
        self.init(
            SIMD4(f[0], f[1], f[2], f[3]), SIMD4(f[4], f[5], f[6], f[7]),
            SIMD4(f[8], f[9], f[10], f[11]), SIMD4(f[12], f[13], f[14], f[15]))
    }

    func apply(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let q = self * SIMD4(p, 1)
        return SIMD3(q.x, q.y, q.z)
    }

    var position: SIMD3<Float> { SIMD3(columns.3.x, columns.3.y, columns.3.z) }
}
