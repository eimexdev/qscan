import SceneKit
import SwiftUI

struct DetailView: View {
    var scan: Scan
    @Environment(Library.self) private var library
    @Environment(Courier.self) private var courier
    @Environment(Namer.self) private var namer
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.plan
    @State private var name = ""
    @State private var renames = false
    @State private var doomed: Scan?
    @State private var connects = false

    enum Mode: String, CaseIterable { case plan = "Plan", model = "3D" }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch mode {
                case .plan:
                    VStack(spacing: 4) {
                        PlanView(shape: scan.shape, labels: true)
                        naming
                    }
                    .padding(12)
                case .model: ModelView(folder: scan.folder)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 18) {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                facts
                // One height for every state, so the plan above holds still.
                delivery.frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            }
            .padding(20)
        }
        .background(Color("Ground"))
        .navigationTitle(scan.manifest.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("More", systemImage: "ellipsis") {
                if !scan.sentTo.isEmpty, courier.computers.count == 1 {
                    Button("Send Again", systemImage: "arrow.up") { courier.send(scan, to: courier.computers[0]) }
                }
                Button("Rename", systemImage: "pencil") { name = scan.manifest.name; renames = true }
                if FileManager.default.fileExists(atPath: usdz.path) {
                    ShareLink("Share 3D Model", item: usdz)
                }
                Button("Delete", systemImage: "trash", role: .destructive) { doomed = scan }
            }
        }
        .alert("Rename Scan", isPresented: $renames) {
            TextField("Name", text: $name)
            Button("Save") { library.rename(scan, to: name) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $connects) { ComputerView() }
        .task(id: scan.id) { await namer.name(scan) }
        .confirmsDelete($doomed) { dismiss(); library.delete($0) }
    }

    private var naming: some View {
        Group {
            if namer.busy.contains(scan.id) {
                HStack(spacing: 8) { ProgressView().controlSize(.mini); Text("Naming the furniture") }
            } else { Text(Namer.obstacle ?? "") }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(minHeight: 20)
    }

    private var usdz: URL { scan.folder.appending(path: "room.usdz") }

    private var facts: some View {
        HStack(alignment: .firstTextBaseline, spacing: 28) {
            fact(Measurement(value: scan.shape.area, unit: UnitArea.squareMeters)
                .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1)))), "Floor")
            fact("\(scan.shape.walls.count)", "Walls")
            fact("\(scan.shape.things.count)", "Objects")
            fact("\(scan.manifest.photos)", "Photos")
        }
    }

    private func fact(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var delivery: some View {
        let job = courier.job(scan), name = job?.to.name ?? "computer"
        if let p = courier.progress, p.scan == scan.id {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: p.fraction)
                HStack {
                    Text("Sending to \(name)")
                    Spacer()
                    if let speed = p.speed { Text("\(Int64(speed).formatted(.byteCount(style: .file)))/s").foregroundStyle(.primary) }
                }
                .font(.headline)
                .monospacedDigit()
                Text("\(Int64(p.sent).formatted(.byteCount(style: .file))) of \(Int64(p.total).formatted(.byteCount(style: .file)))\(p.direct.map { $0 ? ", device to device" : ", through a relay" } ?? "")")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        } else if job != nil {
            HStack(spacing: 14) {
                ProgressView()
                VStack(alignment: .leading, spacing: 2) {
                    if namer.busy.contains(scan.id) {
                        Text("Almost ready to send").font(.headline)
                        Text("It goes as soon as everything has a name.").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("Waiting for \(name)").font(.headline)
                        Text("Run qscan receive there, or ask your agent to. Keep this app open.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Cancel") { courier.cancel(scan) }.buttonStyle(.bordered)
            }
        } else if !scan.sentTo.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if let problem = courier.problem { Text(problem).font(.subheadline).foregroundStyle(.secondary) }
                HStack {
                    Label { Text("Sent to \(scan.sentTo.formatted())") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        .font(.headline)
                    Spacer()
                    if courier.computers.count > 1 {
                        Menu("Send to…") { choices }.buttonStyle(.bordered)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let problem = courier.problem { Text(problem).font(.subheadline).foregroundStyle(.secondary) }
                Group {
                    if courier.computers.count > 1 {
                        Menu { choices } label: { sendLabel("Send to…") }
                    } else if let only = courier.computers.first {
                        Button { courier.send(scan, to: only) } label: { sendLabel("Send to \(only.name)") }
                    } else {
                        Button { connects = true } label: { sendLabel("Send to computer") }
                    }
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }
        }
    }

    private var choices: some View {
        ForEach(courier.computers) { c in Button(c.name, systemImage: "laptopcomputer") { courier.send(scan, to: c) } }
    }

    private func sendLabel(_ text: String) -> some View {
        Label(text, systemImage: "arrow.up").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
    }
}

/// The scan as a model you can turn: walls facing you disappear, so you always see in.
struct ModelView: UIViewRepresentable {
    var folder: URL

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = .clear
        v.allowsCameraControl = true
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.maximumVerticalAngle = 85
        v.antialiasingMode = .multisampling4X
        v.scene = SCNScene()
        let folder = folder
        Task {
            let root = await Task.detached(priority: .userInitiated) { Self.build(folder) }.value
            guard let scene = v.scene else { return }
            scene.rootNode.addChildNode(root)
            let (middle, radius) = root.boundingSphere
            let eye = SCNNode()
            eye.camera = SCNCamera()
            eye.camera?.fieldOfView = 40
            eye.camera?.projectionDirection = .horizontal
            eye.camera?.automaticallyAdjustsZRange = true
            // Far enough back that the whole room fits the width of the screen.
            eye.simdPosition = simd_float3(middle) + simd_normalize([0.45, 0.8, 0.6]) * max(radius, 1) / sin(20 * .pi / 180) * 0.95
            eye.look(at: middle)
            let lamp = SCNNode()
            lamp.light = SCNLight()
            lamp.light?.type = .directional
            lamp.light?.intensity = 750
            eye.addChildNode(lamp)
            let fill = SCNNode()
            fill.light = SCNLight()
            fill.light?.type = .ambient
            fill.light?.intensity = 420
            scene.rootNode.addChildNode(eye)
            scene.rootNode.addChildNode(fill)
            v.pointOfView = eye
            v.defaultCameraController.target = middle
        }
        return v
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    nonisolated static func build(_ folder: URL) -> SCNNode {
        let root = SCNNode()
        let room: RoomFile = load(folder.appending(path: "room.json")) ?? RoomFile()
        if let mesh = Core.geometry(folder.appending(path: "mesh.ply")) {
            let m = SCNMaterial()
            m.diffuse.contents = UIColor(red: 0.86, green: 0.85, blue: 0.82, alpha: 1)
            m.lightingModel = .lambert
            m.cullMode = .back
            mesh.materials = [m]
            root.addChildNode(SCNNode(geometry: mesh))
            for s in room.surfaces where s.kind == "window" || s.kind == "door" {
                root.addChildNode(box(s.size[0], s.size[1], 0.05, s.transform, 0.85, s.kind == "door" ? door : glass))
            }
        } else {
            for s in room.surfaces where s.kind != "opening" {
                root.addChildNode(box(s.size[0], max(s.size[1], 0.01), s.kind == "wall" ? 0.02 : 0.05, s.transform, s.kind == "wall" ? 0.5 : 0.9))
            }
        }
        for o in room.objects { root.addChildNode(box(o.size[0], o.size[1], o.size[2], o.transform, 0.45)) }
        return root
    }

    private nonisolated static let thing = UIColor(red: 0.42, green: 0.56, blue: 0.76, alpha: 1)
    private nonisolated static let glass = UIColor(red: 0.40, green: 0.68, blue: 0.96, alpha: 1)
    private nonisolated static let door = UIColor(red: 0.93, green: 0.42, blue: 0.27, alpha: 1)

    private nonisolated static func box(_ w: Double, _ h: Double, _ d: Double, _ at: [Double], _ opacity: Double, _ color: UIColor = thing) -> SCNNode {
        let g = SCNBox(width: w, height: h, length: d, chamferRadius: 0)
        let m = SCNMaterial()
        m.diffuse.contents = color.withAlphaComponent(opacity)
        m.lightingModel = .lambert
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.simdTransform = simd_float4x4(list: at)
        return n
    }
}
