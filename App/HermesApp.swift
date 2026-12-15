import SwiftUI

@main
@MainActor
struct HermesApp: App {
    @StateObject private var store = HermesStore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}

@MainActor
struct RootView: View {
    @EnvironmentObject var store: HermesStore

    var body: some View {
        if store.configured {
            SessionListView()
        } else {
            SetupView()
        }
    }
}
