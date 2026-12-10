import SwiftUI
import SwiftData
import CoreLocation

struct DashboardView: View {
    @Environment(LocationController.self) private var controller
    @Query(sort: \LocationEvent.timestamp, order: .reverse) private var events: [LocationEvent]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    simulationCard
                    systemCard
                    backendCard
                    historyCard
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Dashboard")
            .refreshable { await controller.refreshStatus() }
        }
    }

    // MARK: Cards

    private var simulationCard: some View {
        Card(title: "Simulation", systemImage: "location.circle") {
            if let a = controller.active {
                Text(a.label).font(.title3.weight(.semibold))
                CoordinateText(coordinate: a.coordinate)
                KeyValueRow(key: "Active since", value: a.since.formatted(date: .abbreviated, time: .shortened))
                VerificationBadge(verification: controller.verification)
                if let p = controller.routeProgress {
                    ProgressView(value: p) { Text("Route in progress") }
                }
                HStack {
                    Button { controller.reverify() } label: { Label("Re-check", systemImage: "arrow.clockwise") }
                        .buttonStyle(.bordered)
                    Button { Task { await controller.teleport(to: a.coordinate, label: a.label) } } label: {
                        Label("Re-apply", systemImage: "location")
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Button(role: .destructive) { Task { await controller.clear() } } label: {
                        Label("Reset to real", systemImage: "location.slash")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .disabled(controller.busy)
            } else {
                Text("No simulation active. iOS is using real positioning (GNSS, Wi-Fi, cell).")
                    .foregroundStyle(.secondary)
                Button(role: .destructive) { Task { await controller.clear() } } label: {
                    Label("Force reset on device", systemImage: "location.slash")
                }
                .buttonStyle(.bordered)
                .disabled(controller.busy || controller.backendStatus.phase != .ready)
                Text("Use this if the device still shows an old simulated position after a crash or disconnect.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var systemCard: some View {
        Card(title: "What iOS reports", systemImage: "iphone.gen3") {
            if let l = controller.probe.latest {
                CoordinateText(coordinate: l.coordinate)
                KeyValueRow(key: "Horizontal accuracy", value: String(format: "± %.0f m", l.horizontalAccuracy))
                KeyValueRow(key: "Fix time", value: l.timestamp.formatted(date: .omitted, time: .standard))
                KeyValueRow(key: "isSimulatedBySoftware", value: flag(controller.probe.simulatedFlag))
                KeyValueRow(key: "isProducedByAccessory", value: flag(controller.probe.accessoryFlag))
                if let a = controller.active {
                    KeyValueRow(key: "Distance to target", value: Geo.humanDistance(Geo.distance(l.coordinate, a.coordinate)))
                }
            } else {
                Text(controller.probe.authorization == .denied
                     ? "Location access is denied. Enable it in iOS Settings › Privacy › Location Services › Meridian so the app can verify simulations."
                     : "Waiting for a location fix…")
                    .foregroundStyle(.secondary)
                if controller.probe.authorization == .notDetermined {
                    Button("Allow location access") { controller.probe.requestAccess() }.buttonStyle(.bordered)
                }
            }
            if controller.probe.accuracyAuthorization == .reducedAccuracy {
                Label("Precise Location is off for Meridian – verification is approximate.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            Text("This is the same CoreLocation feed every app receives. A match here means the simulation is system-wide; it does not prove a given app accepts it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var backendCard: some View {
        let s = controller.backendStatus
        return Card(title: "Backend", systemImage: "cable.connector") {
            HStack { Text(controller.backendKind.title).font(.subheadline.weight(.medium)); Spacer(); StatusPill(status: s) }
            if let v = s.iosVersion { KeyValueRow(key: "iOS", value: v) }
            if let dm = s.developerModeEnabled { KeyValueRow(key: "Developer Mode", value: dm ? "On" : "Off") }
            if let ddi = s.ddiMounted { KeyValueRow(key: "Developer Disk Image", value: ddi ? "Mounted" : "Not mounted") }
            if let d = s.detail { KeyValueRow(key: "Transport", value: d) }
            if case .error(let msg) = s.phase { Text(msg).font(.footnote).foregroundStyle(.red) }
            Button { Task { await controller.connect() } } label: { Label("Reconnect", systemImage: "arrow.triangle.2.circlepath") }
                .buttonStyle(.bordered)
        }
    }

    private var historyCard: some View {
        Card(title: "Activity", systemImage: "clock.arrow.circlepath") {
            if events.isEmpty {
                Text("No activity yet.").foregroundStyle(.secondary)
            }
            ForEach(events.prefix(25)) { e in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon(e)).foregroundStyle(e.succeeded ? Color.accentColor : .red).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.label).font(.subheadline).lineLimit(1)
                        Text("\(e.timestamp.formatted(date: .abbreviated, time: .shortened)) · \(e.backend)\(e.detail.isEmpty ? "" : " · " + e.detail)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    if e.kind == .set, let c = e.coordinate {
                        Button { Task { await controller.teleport(to: c, label: e.label) } } label: { Image(systemName: "arrow.uturn.forward.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Go here again")
                    }
                }
            }
        }
    }

    private func flag(_ b: Bool?) -> String { b.map { $0 ? "true" : "false" } ?? "n/a" }

    private func icon(_ e: LocationEvent) -> String {
        switch e.kind {
        case .set: "location.fill"
        case .clear: "location.slash"
        case .routeStart: "figure.walk"
        case .routeStop: "flag.checkered"
        case .verify: e.succeeded ? "checkmark.seal" : "exclamationmark.triangle"
        }
    }
}
