import SwiftUI
import SwiftData

@main
struct MeridianApp: App {
    private let container: ModelContainer
    @State private var controller: LocationController

    init() {
        let container: ModelContainer
        do {
            container = try ModelContainer(for: SavedPlace.self, LocationEvent.self, CompatibilityRecord.self)
        } catch {
            // Schema changed during development: fall back to an in-memory store
            // rather than crashing; the dashboard shows nothing persisted.
            container = try! ModelContainer(for: SavedPlace.self, LocationEvent.self, CompatibilityRecord.self,
                                            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
        self.container = container
        _controller = State(initialValue: LocationController(container: container))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(controller)
                .task { await controller.bootstrap() }
                .onOpenURL { url in _ = controller.applyPairingURL(url) }
        }
        .modelContainer(container)
    }
}
