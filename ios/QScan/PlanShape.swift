import SwiftUI
import simd

/// A room seen from above, as `Core.drawing` works it out. Points are metres, Y down.
struct PlanShape: Equatable, Decodable {
    struct Line: Equatable, Decodable {
        var a, b: CGPoint
        init(from d: Decoder) throws {
            let v = try [Double](from: d)
            guard v.count == 4 else { throw CocoaError(.coderReadCorrupt) }
            a = CGPoint(x: v[0], y: v[1])
            b = CGPoint(x: v[2], y: v[3])
        }
    }
    struct Thing: Equatable, Decodable {
        var label: String
        /// Width, depth, height in metres.
        var size: [Double]
        var corners: [CGPoint]
        var area: Double { size[0] * size[1] }
        var center: CGPoint { CGPoint(x: corners.map(\.x).reduce(0, +) / CGFloat(corners.count), y: corners.map(\.y).reduce(0, +) / CGFloat(corners.count)) }
    }
    /// How the phone's own space was turned and shifted onto the page.
    struct Frame: Equatable, Decodable { var angle_deg = 0.0, dx = 0.0, dy = 0.0 }

    var walls: [Line] = []
    var doors: [Line] = []
    var windows: [Line] = []
    var openings: [Line] = []
    var things: [Thing] = []
    var floor: [CGPoint] = []
    /// Square metres.
    var area = 0.0
    var frame = Frame()

    /// Where a point in the phone's space falls on the page.
    func place(_ p: SIMD3<Float>) -> CGPoint {
        let t = frame.angle_deg * .pi / 180, x = Double(p.x), y = -Double(p.z)
        return CGPoint(x: x * cos(t) - y * sin(t) + frame.dx, y: -(x * sin(t) + y * cos(t) + frame.dy))
    }

    var bounds: CGRect {
        let all = walls.flatMap { [$0.a, $0.b] } + floor + things.flatMap(\.corners)
        guard let first = all.first else { return .zero }
        return all.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }
}

/// Draws a `PlanShape` to fit, with an optional marker for where the phone is.
struct PlanView: View {
    var shape: PlanShape
    var labels = false
    var here: CGPoint?
    var heading: Angle?

    var body: some View {
        Canvas { ctx, size in
            var box = shape.bounds
            if let here { box = box.union(CGRect(origin: here, size: .zero)) }
            box = box.insetBy(dx: -0.35, dy: -0.35)
            let scale = min(size.width / box.width, size.height / box.height)
            guard scale.isFinite, scale > 0 else { return }
            func at(_ p: CGPoint) -> CGPoint {
                CGPoint(x: (p.x - box.midX) * scale + size.width / 2, y: (p.y - box.midY) * scale + size.height / 2)
            }
            func path(_ points: [CGPoint], closed: Bool = true) -> Path {
                Path { p in p.addLines(points.map(at)); if closed { p.closeSubpath() } }
            }
            let wall = max(2.5, 0.1 * scale)

            if shape.floor.count > 2 { ctx.fill(path(shape.floor), with: .color(.planFloor)) }
            for t in shape.things {
                ctx.fill(path(t.corners), with: .color(.planThing))
                ctx.stroke(path(t.corners), with: .color(.planThingEdge), lineWidth: 1)
            }
            for l in shape.walls {
                ctx.stroke(path([l.a, l.b], closed: false), with: .color(.primary), style: StrokeStyle(lineWidth: wall, lineCap: .square))
            }
            for l in shape.openings + shape.doors + shape.windows {
                ctx.stroke(path([l.a, l.b], closed: false), with: .color(.planFloor), lineWidth: wall + 1)
            }
            for l in shape.doors {
                ctx.stroke(path([l.a, l.b], closed: false), with: .color(.accentColor), lineWidth: max(1.5, wall * 0.35))
            }
            for l in shape.windows {
                ctx.stroke(path([l.a, l.b], closed: false), with: .color(.planGlass), lineWidth: max(1.5, wall * 0.5))
            }
            if labels {
                // Big things first. A cupboard hanging over a counter may go without.
                var taken: [CGRect] = []
                for t in shape.things.sorted(by: { $0.area > $1.area }) {
                    name(t, in: path(t.corners).boundingRect, at: at(t.center), &taken, &ctx)
                }
            }
            if let here {
                let p = at(here)
                if let heading {
                    let cone = Path { c in
                        c.move(to: p)
                        c.addArc(center: p, radius: 26, startAngle: heading - .degrees(30), endAngle: heading + .degrees(30), clockwise: false)
                        c.closeSubpath()
                    }
                    ctx.fill(cone, with: .color(.accentColor.opacity(0.3)))
                }
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.accentColor))
            }
        }
    }

    /// Writes what a thing is on it: on one line or two, across or up the page, or just the last
    /// word, whichever fits first. A small thing with no room for any of them gets the last word,
    /// and nothing is written over a name already there.
    private func name(_ t: PlanShape.Thing, in box: CGRect, at spot: CGPoint, _ taken: inout [CGRect], _ ctx: inout GraphicsContext) {
        let full = t.label.sentence, words = full.split(separator: " ").map(String.init)
        let short = [(words.last ?? full).sentence]
        var stacked = [full]
        if words.count > 1 { stacked = [words.dropLast().joined(separator: " "), words.last!] }
        let far = CGSize(width: 1000, height: 1000)
        func drawn(_ lines: [String]) -> [(text: GraphicsContext.ResolvedText, size: CGSize)] {
            lines.map { let r = ctx.resolve(Text($0).font(.caption2.weight(.medium)).foregroundStyle(.secondary)); return (r, r.measure(in: far)) }
        }
        let ways = [([full], false), (stacked, false), ([full], true), (stacked, true), (short, false), (short, true)]
        func room(_ lines: [String], _ up: Bool) -> CGRect {
            let d = drawn(lines), long = d.map(\.size.width).max()!, thick = d.map(\.size.height).reduce(0, +)
            let w = up ? thick : long, h = up ? long : thick
            return CGRect(x: spot.x - w / 2, y: spot.y - h / 2, width: w, height: h)
        }
        func free(_ r: CGRect) -> Bool { !taken.contains { $0.insetBy(dx: 1, dy: 2).intersects(r) } }
        let fitting = ways.first { lines, up in
            let r = room(lines, up)
            // One line may stick out a little above and below; it is still easy to read.
            let slack = lines.count == 1 ? 0.7 : 1
            return (up ? r.height + 4 < box.height && r.width * slack < box.width : r.width + 4 < box.width && r.height * slack < box.height) && free(r)
        }
        let along = box.height > box.width
        guard let (lines, up) = fitting ?? (free(room(short, along)) ? (short, along) : nil) else { return }
        taken.append(room(lines, up))
        // Too long for its box even so: a little smaller, as far as it stays readable.
        let shrink = fitting == nil ? min(1, max(0.75, ((up ? box.height : box.width) - 3) / drawn(lines)[0].size.width)) : 1
        ctx.drawLayer { l in
            l.translateBy(x: spot.x, y: spot.y)
            if up { l.rotate(by: .degrees(-90)) }
            l.scaleBy(x: shrink, y: shrink)
            let d = drawn(lines)
            var y = -d.map(\.size.height).reduce(0, +) / 2
            for (text, size) in d {
                l.draw(text, at: CGPoint(x: 0, y: y + size.height / 2))
                y += size.height
            }
        }
    }
}

extension Color {
    static let planFloor = Color("PlanFloor")
    static let planThing = Color("PlanThing")
    static let planThingEdge = Color("PlanThingEdge")
    static let planGlass = Color("PlanGlass")
}

extension String {
    /// "TV stand" and "Coffee table", where `capitalized` would give "Tv Stand".
    var sentence: String { prefix(1).uppercased() + dropFirst() }
}
