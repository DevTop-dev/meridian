import SwiftUI

struct RootView: View {
    @Environment(LocationController.self) private var controller
    @State private var tab: Tab = .map

    enum Tab: Hashable { case map, dashboard, places, lab, settings }

    var body: some View {
        TabView(selection: $tab) {
            MapScreen()
                .tabItem { Label("Map", systemImage: "map") }.tag(Tab.map)
            DashboardView()
                .tabItem { Label("Dashboard", systemImage: "gauge.with.dots.needle.33percent") }.tag(Tab.dashboard)
            PlacesView()
                .tabItem { Label("Places", systemImage: "star") }.tag(Tab.places)
            VerificationLabView()
                .tabItem { Label("Lab", systemImage: "checkmark.seal") }.tag(Tab.lab)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag(Tab.settings)
        }
        .tint(.accentColor)
        .alert("Something went wrong",
               isPresented: Binding(get: { controller.lastError != nil },
                                    set: { if !$0 { controller.lastError = nil } })) {
            Button("OK", role: .cancel) {}
            if controller.backendStatus.phase != .ready {
                Button("Open Settings") { tab = .settings }
            }
        } message: {
            Text(controller.lastError ?? "")
        }
    }
}
