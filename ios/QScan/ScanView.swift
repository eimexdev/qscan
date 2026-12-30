import AVFoundation
import SwiftUI

/// The scanning screen.
struct ScanView: View {
    @State var session: ScanSession
    var finished: (Scan) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showsMesh = true
    @State private var confirmsExit = false
    @State private var blocked = false

    var body: some View {
        ZStack {
            LiveView(session: session, showsMesh: showsMesh).ignoresSafeArea()
            if session.phase == .finishing { finishing } else { controls }
        }
        .background(.black)
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .task {
            if await AVCaptureDevice.requestAccess(for: .video) { session.start() } else { blocked = true }
        }
        .onChange(of: session.phase) { _, phase in
            if case .done(let scan) = phase { finished(scan) }
        }
        .sensoryFeedback(.success, trigger: session.phase) { _, new in if case .done = new { true } else { false } }
        .sensoryFeedback(.impact(weight: .light), trigger: session.shape.walls.count) { old, new in new > old }
        .alert("Camera access is off", isPresented: $blocked) {
            Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!); dismiss() }
            Button("Cancel", role: .cancel) { dismiss() }
        } message: { Text("qScan needs the camera to see the room.") }
        .alert("Nothing to save", isPresented: failed) {
            Button("OK") { dismiss() }
        } message: { if case .failed(let why) = session.phase { Text(why) } }
    }

    private var failed: Binding<Bool> {
        Binding { if case .failed = session.phase { true } else { false } } set: { _ in }
    }

    private var controls: some View {
        VStack {
            HStack(alignment: .top) {
                Button("Cancel", systemImage: "xmark") {
                    if session.shape.walls.isEmpty { session.cancel(); dismiss() } else { confirmsExit = true }
                }
                .labelStyle(.iconOnly)
                .confirmationDialog("Discard this scan?", isPresented: $confirmsExit, titleVisibility: .visible) {
                    Button("Discard Scan", role: .destructive) { session.cancel(); dismiss() }
                }
                Spacer()
                TimelineView(.periodic(from: session.started, by: 1)) { t in
                    Text(Duration.seconds(max(0, t.date.timeIntervalSince(session.started))), format: .time(pattern: .minuteSecond))
                        .font(.body.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .glassEffect()
                }
                .opacity(session.phase == .scanning ? 1 : 0)
                Spacer()
                Toggle("Show depth mesh", systemImage: "square.grid.3x3.topleft.filled", isOn: $showsMesh)
                    .labelStyle(.iconOnly)
                    .toggleStyle(.button)
                    .disabled(!session.hasMesh)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)

            Text(advice)
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .glassEffect()
                .opacity(advice.isEmpty ? 0 : 1)
                .animation(.easeOut(duration: 0.2), value: advice)
                .padding(.top, 12)

            Spacer()

            VStack(spacing: 16) {
                plan
                Button { session.finish() } label: {
                    Text("Finish").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(session.shape.walls.isEmpty)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    /// The floor plan drawing itself, with you in it.
    private var plan: some View {
        HStack(spacing: 16) {
            PlanView(shape: session.shape, here: session.here, heading: session.heading.map { .radians($0.radians) })
                .frame(height: 132)
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 8) {
                count(session.shape.walls.count, "wall")
                count(session.shape.doors.count + session.shape.windows.count, "opening")
                count(session.shape.things.count, "object")
                count(session.photoCount, "photo")
            }
            .font(.subheadline)
            .frame(width: 96, alignment: .leading)
        }
        .padding(16)
        .glassEffect(in: .rect(cornerRadius: 28))
    }

    private func count(_ n: Int, _ noun: String) -> some View {
        Text("\(Text("\(n)").fontWeight(.semibold).monospacedDigit()) \(noun)\(n == 1 ? "" : "s")")
            .contentTransition(.numericText())
            .animation(.snappy, value: n)
    }

    private var advice: String {
        if let hint = session.hint { return hint }
        if session.phase == .starting { return "Starting the scanner…" }
        return session.shape.walls.isEmpty ? "Aim at a wall, then walk the room slowly" : ""
    }

    private var finishing: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text("Building your room").font(.headline)
        }
        .padding(32)
        .glassEffect(in: .rect(cornerRadius: 28))
    }
}
