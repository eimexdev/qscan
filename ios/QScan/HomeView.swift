import SwiftUI

struct HomeView: View {
    @Environment(Library.self) private var library
    @Environment(Courier.self) private var courier
    @State private var path: [String] = []
    @State private var session: ScanSession?
    @State private var showsComputer = false
    @State private var doomed: Scan?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                if library.scans.isEmpty { empty } else { grid }
            }
            .background(Color("Ground"))
            .navigationTitle("Scans")
            .navigationDestination(for: String.self) { id in
                if let scan = library.scans.first(where: { $0.id == id }) { DetailView(scan: scan) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(courier.computers.isEmpty ? "Connect a computer" : "Computers", systemImage: courier.computers.isEmpty ? "laptopcomputer.slash" : "laptopcomputer") {
                        showsComputer = true
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { newScan }
        }
        .sheet(isPresented: $showsComputer) { ComputerView() }
        .confirmsDelete($doomed) { library.delete($0) }
        .fullScreenCover(isPresented: Binding { session != nil } set: { if !$0 { session = nil } }) {
            if let session {
                ScanView(session: session) { scan in
                    self.session = nil
                    path = [scan.id]
                }
            }
        }
    }

    private var newScan: some View {
        VStack(spacing: 8) {
            Button { begin() } label: {
                Label("New Scan", systemImage: "viewfinder").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(!canScan)
            if !canScan {
                Text("Scanning needs an iPhone Pro with LiDAR.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    #if targetEnvironment(simulator)
    // No LiDAR here, so a made-up room stands in and everything after the scan can be tested.
    private var canScan: Bool { true }
    private func begin() {
        if let scan = Demo.scan(into: library) { path = [scan.id] }
    }
    #else
    private var canScan: Bool { ScanSession.isSupported }
    private func begin() { session = ScanSession(library) }
    #endif

    private var empty: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Walk around a room and it becomes a floor plan, a 3D model and photos you can measure from.")
                .font(.title3)
                .foregroundStyle(.secondary)
            if courier.computers.isEmpty {
                Button { showsComputer = true } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "laptopcomputer").font(.title2).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connect your computer").font(.headline)
                            Text("Then sending a scan takes one tap").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(18)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(20)
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 22) {
            ForEach(library.scans) { scan in
                NavigationLink(value: scan.id) { card(scan) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Delete", systemImage: "trash", role: .destructive) { doomed = scan }
                    }
            }
        }
        .padding(20)
    }

    private func card(_ scan: Scan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PlanView(shape: scan.shape)
                .padding(8)
                .aspectRatio(1, contentMode: .fit)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
            VStack(alignment: .leading, spacing: 2) {
                Text(scan.manifest.name).font(.headline).lineLimit(1)
                HStack(spacing: 5) {
                    DeliveryIcon(scan: scan)
                    Text(scan.date, format: .relative(presentation: .named))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }
        .contentShape(.rect)
    }
}

/// Whether a scan was sent, or is on its way.
struct DeliveryIcon: View {
    var scan: Scan
    @Environment(Courier.self) private var courier

    var body: some View {
        if let p = courier.progress, p.scan == scan.id {
            ProgressView(value: p.fraction).progressViewStyle(.circular).controlSize(.mini)
        } else if courier.job(scan) != nil {
            Image(systemName: "clock").accessibilityLabel("Waiting to send")
        } else if !scan.sentTo.isEmpty {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Sent to \(scan.sentTo.formatted())")
        }
    }
}

extension View {
    /// The one place a scan is deleted from, so the warning about unsent scans is always shown.
    func confirmsDelete(_ scan: Binding<Scan?>, delete: @escaping (Scan) -> Void) -> some View {
        confirmationDialog("Delete this scan?", isPresented: Binding { scan.wrappedValue != nil } set: { if !$0 { scan.wrappedValue = nil } },
                           titleVisibility: .visible, presenting: scan.wrappedValue) { s in
            Button("Delete Scan", role: .destructive) { delete(s) }
        } message: { s in
            Text(s.sentTo.isEmpty ? "It hasn't been sent anywhere, so this can't be undone." : "What you sent to \(s.sentTo.formatted()) stays there.")
        }
    }
}
