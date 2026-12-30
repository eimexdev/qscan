import SwiftUI
import VisionKit

/// The computers scans can go to, and connecting another.
struct ComputerView: View {
    @Environment(Courier.self) private var courier
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var scanning = false
    @State private var pasted = ""
    @State private var found: Computer?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                if courier.computers.isEmpty || adding { connect } else { connected }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color("Ground"))
            .navigationTitle(courier.computers.isEmpty || adding ? "Connect a Computer" : "Computers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $scanning) {
                CodeScanner { found = $0; scanning = false }.ignoresSafeArea()
            }
            .modifier(PairPrompt(computer: $found))
            .onChange(of: courier.computers) { adding = false; pasted = "" }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var connected: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(courier.computers) { c in
                    if c.id != courier.computers.first?.id { Divider().padding(.leading, 54) }
                    HStack(spacing: 14) {
                        Image(systemName: "laptopcomputer").foregroundStyle(.tint).frame(width: 24)
                        Text(c.name).font(.headline).lineLimit(1)
                        Spacer()
                        Button("Disconnect", role: .destructive) { courier.unpair(c) }.font(.subheadline)
                            .accessibilityLabel("Disconnect \(c.name)")
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
        }
        .scrollBounceBehavior(.basedOnSize)
        Button("Connect Another Computer") { adding = true }.buttonStyle(.bordered).controlSize(.large).frame(maxWidth: .infinity)
    }

    @ViewBuilder private var connect: some View {
        Text("Run \(Text("qscan pair").font(.body.monospaced().weight(.semibold))) on your computer, then paste or scan the code it shows. You do this once for each computer.")
        VStack(alignment: .leading, spacing: 8) {
            TextField("Paste the code", text: $pasted)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(.horizontal, 16)
                .frame(height: 52)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
                .onChange(of: pasted) { found = code }
                .onSubmit { found = code }
            if !pasted.isEmpty, code == nil {
                Text("That isn't a whole pairing code. It starts with qscan://").font(.footnote).foregroundStyle(.secondary)
            }
        }
        Spacer()
        Button { scanning = true } label: {
            Label("Scan Code", systemImage: "qrcode.viewfinder").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(!DataScannerViewController.isSupported)
    }

    /// What the field holds, if it is a code. A terminal may have broken it over several lines.
    private var code: Computer? { URL(string: pasted.filter { !$0.isWhitespace }).flatMap(Computer.init) }
}

/// Asks before trusting a code. A link can open this too, so it must never pair silently.
struct PairPrompt: ViewModifier {
    @Binding var computer: Computer?
    @Environment(Courier.self) private var courier
    @State private var connecting = false
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .alert("Send your scans to \(computer?.name ?? "")?", isPresented: Binding { computer != nil && !connecting } set: { if !$0 && !connecting { computer = nil } }, presenting: computer) { c in
                Button("Connect") { connect(c) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("Scans include photos of the room. Only connect to a computer you trust.") }
            .alert("Couldn't connect", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
                Button("OK") {}
            } message: { Text(problem ?? "") }
            .overlay {
                if connecting {
                    ProgressView("Connecting").padding(28).glassEffect(in: .rect(cornerRadius: 24))
                }
            }
    }

    private func connect(_ c: Computer) {
        connecting = true
        Task {
            do { try await courier.pair(c) } catch {
                problem = (error as? WireError)?.message ?? "\(c.name) didn't answer. Check that qscan pair is still waiting there, then try again."
            }
            connecting = false
            computer = nil
        }
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    var found: (Computer) -> Void

    func makeCoordinator() -> Finder { Finder(found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        v.delegate = context.coordinator
        return v
    }

    func updateUIViewController(_ v: DataScannerViewController, context: Context) { try? v.startScanning() }
    static func dismantleUIViewController(_ v: DataScannerViewController, coordinator: Finder) { v.stopScanning() }

    final class Finder: DataScannerViewControllerDelegate {
        private let found: (Computer) -> Void
        private var done = false
        init(_ found: @escaping (Computer) -> Void) { self.found = found }

        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                guard !done, let text = code.payloadStringValue, let url = URL(string: text), let c = Computer(url) else { continue }
                done = true
                found(c)
            }
        }
    }
}
