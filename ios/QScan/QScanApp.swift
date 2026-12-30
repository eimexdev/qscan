import SwiftUI

@main
struct QScanApp: App {
    @State private var library: Library
    @State private var courier: Courier
    @State private var namer: Namer
    @State private var offered: Computer?

    init() {
        let l = Library()
        let n = Namer(l)
        _library = State(initialValue: l)
        _courier = State(initialValue: Courier(l, n))
        _namer = State(initialValue: n)
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .modifier(PairPrompt(computer: $offered))
                .environment(library)
                .environment(courier)
                .environment(namer)
                // The iPhone's own Camera app opens the pairing code here.
                .onOpenURL { offered = Computer($0) }
        }
    }
}
