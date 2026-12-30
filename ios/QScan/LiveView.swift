import ARKit
import SceneKit
import SwiftUI

/// The camera with the scan drawn over it: the LiDAR mesh coloured by distance, and the walls,
/// doors and furniture found so far.
struct LiveView: UIViewRepresentable {
    var session: ScanSession
    var showsMesh: Bool

    func makeUIView(context: Context) -> LiveUIView { LiveUIView(session) }
    func updateUIView(_ view: LiveUIView, context: Context) { view.showsMesh = showsMesh }
    static func dismantleUIView(_ view: LiveUIView, coordinator: ()) { view.stop() }
}

final class LiveUIView: UIView, ARSCNViewDelegate {
    var showsMesh = true {
        didSet {
            guard showsMesh != oldValue else { return }
            for n in scene.scene.rootNode.childNodes where n.name == Self.meshName { n.isHidden = !showsMesh }
        }
    }
    private static let meshName = "mesh"

    private let session: ScanSession
    private let scene = ARSCNView()
    private let wallLines = CAShapeLayer()
    private let doorLines = CAShapeLayer()
    private let glassLines = CAShapeLayer()
    private let thingLines = CAShapeLayer()
    private var link: CADisplayLink?
    private let meshMaterial = LiveUIView.depthMaterial()

    init(_ session: ScanSession) {
        self.session = session
        super.init(frame: .zero)
        backgroundColor = .black
        scene.session = session.ar
        scene.delegate = self
        scene.automaticallyUpdatesLighting = false
        addSubview(scene)
        for (layer, color, width) in [(thingLines, UIColor(white: 1, alpha: 0.75), 1.5), (wallLines, .white, 3), (glassLines, UIColor(named: "PlanGlass")!, 3), (doorLines, UIColor(named: "Accent")!, 3)] {
            layer.strokeColor = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).cgColor
            layer.fillColor = nil
            layer.lineWidth = width
            layer.lineJoin = .round
            layer.lineCap = .round
            layer.shadowOpacity = 0.35
            layer.shadowRadius = 2
            layer.shadowOffset = .zero
            self.layer.addSublayer(layer)
        }
        let link = CADisplayLink(target: WeakTick(self), selector: #selector(WeakTick.fire))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    required init?(coder: NSCoder) { fatalError() }

    func stop() { link?.invalidate(); link = nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        scene.frame = bounds
    }

    fileprivate func tick() {
        guard bounds.width > 0, let frame = session.ar.currentFrame else { return }
        session.tick(frame)
        let paths = Core.project(
            session.edges, view: frame.camera.viewMatrix(for: .portrait),
            lens: frame.camera.projectionMatrix(for: .portrait, viewportSize: bounds.size, zNear: 0.05, zFar: 50), size: bounds.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (kind, layer) in [(Core.Kind.wall, wallLines), (.door, doorLines), (.window, glassLines), (.thing, thingLines)] {
            layer.path = paths[kind.rawValue]
        }
        CATransaction.commit()
    }

    // MARK: Mesh

    func renderer(_ renderer: any SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
        guard anchor is ARMeshAnchor else { return nil }
        let node = SCNNode()
        node.name = Self.meshName
        node.isHidden = !showsMesh
        return node
    }

    func renderer(_ renderer: any SCNSceneRenderer, didAdd node: SCNNode, for anchor: ARAnchor) {
        update(node, anchor)
    }

    func renderer(_ renderer: any SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) { update(node, anchor) }

    private func update(_ node: SCNNode, _ anchor: ARAnchor) {
        guard let anchor = anchor as? ARMeshAnchor else { return }
        let g = anchor.geometry
        let source = SCNGeometrySource(
            buffer: g.vertices.buffer, vertexFormat: g.vertices.format, semantic: .vertex,
            vertexCount: g.vertices.count, dataOffset: g.vertices.offset, dataStride: g.vertices.stride)
        // Copied, because ARKit reuses its buffers.
        let faces = SCNGeometryElement(
            data: Data(bytes: g.faces.buffer.contents(), count: g.faces.count * g.faces.indexCountPerPrimitive * g.faces.bytesPerIndex),
            primitiveType: .triangles, primitiveCount: g.faces.count, bytesPerIndex: g.faces.bytesPerIndex)
        let geometry = SCNGeometry(sources: [source], elements: [faces])
        geometry.materials = [meshMaterial]
        node.geometry = geometry
    }

    /// A wireframe that runs from warm nearby to blue across the room.
    private static func depthMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.fillMode = .lines
        m.isDoubleSided = true
        m.diffuse.contents = UIColor.white
        m.shaderModifiers = [.fragment: """
        float d = clamp((-_surface.position.z - 0.4) / 4.6, 0.0, 1.0);
        float3 near = float3(1.0, 0.42, 0.24), mid = float3(1.0, 0.77, 0.34), far = float3(0.28, 0.77, 0.70), end = float3(0.25, 0.47, 0.85);
        float3 c = d < 0.33 ? mix(near, mid, d / 0.33) : d < 0.66 ? mix(mid, far, (d - 0.33) / 0.33) : mix(far, end, (d - 0.66) / 0.34);
        // SceneKit blends in linear light, so the colours have to be linear too or they wash out.
        float a = 0.85;
        _output.color = float4(pow(c, float3(2.2)) * a, a);
        """]
        m.blendMode = .alpha
        return m
    }
}

/// Keeps the display link from holding its view alive.
private final class WeakTick {
    weak var view: LiveUIView?
    init(_ view: LiveUIView) { self.view = view }
    @MainActor @objc func fire() { view?.tick() }
}
