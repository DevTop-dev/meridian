import SwiftUI
import MapKit
import SwiftData

struct MapScreen: View {
    @Environment(LocationController.self) private var controller
    @Environment(\.modelContext) private var context

    @State private var camera: MapCameraPosition = .automatic
    @State private var selected: CLLocationCoordinate2D?
    @State private var selectedLabel: String?
    @State private var search = PlaceSearch()
    @State private var showCoordinateSheet = false
    @State private var mode: Mode = .teleport
    @State private var routePoints: [CLLocationCoordinate2D] = []
    @State private var routePreset: RoutePlan.Preset = .walk
    @State private var mapStyleHybrid = false
    @FocusState private var searchFocused: Bool

    enum Mode: String, CaseIterable, Identifiable { case teleport = "Teleport", route = "Route"; var id: String { rawValue } }

    var body: some View {
        NavigationStack {
            MapReader { proxy in
                Map(position: $camera) {
                    if let a = controller.active {
                        Annotation("Simulated", coordinate: a.coordinate, anchor: .center) {
                            SimulatedDot()
                        }
                    }
                    if let real = controller.probe.latest, controller.active == nil {
                        Annotation("iOS location", coordinate: real.coordinate, anchor: .center) {
                            Circle().fill(.blue).stroke(.white, lineWidth: 3).frame(width: 16, height: 16)
                        }
                    }
                    if mode == .teleport, let s = selected {
                        Marker(selectedLabel ?? "Selected", systemImage: "mappin", coordinate: s).tint(.red)
                    }
                    if mode == .route, !routePoints.isEmpty {
                        MapPolyline(coordinates: routePoints).stroke(.orange, lineWidth: 4)
                        ForEach(Array(routePoints.enumerated()), id: \.offset) { i, p in
                            Annotation("", coordinate: p) {
                                Text("\(i + 1)").font(.caption2.bold()).foregroundStyle(.white)
                                    .frame(width: 20, height: 20).background(.orange, in: Circle())
                            }
                        }
                    }
                }
                .mapStyle(mapStyleHybrid ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic, pointsOfInterest: .including([.airport, .publicTransport, .park, .stadium])))
                .mapControls { MapCompass(); MapScaleView(); MapPitchToggle() }
                .onTapGesture { point in
                    searchFocused = false
                    guard let c = proxy.convert(point, from: .local) else { return }
                    select(c, label: nil)
                }
            }
            .safeAreaInset(edge: .top) { searchBar }
            .safeAreaInset(edge: .bottom) { bottomPanel }
            .navigationTitle("Meridian")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { StatusPill(status: controller.backendStatus) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { mapStyleHybrid.toggle() } label: { Image(systemName: mapStyleHybrid ? "map" : "globe.europe.africa") }
                        .accessibilityLabel("Toggle satellite")
                    Button { showCoordinateSheet = true } label: { Image(systemName: "number") }
                        .accessibilityLabel("Enter coordinates")
                }
            }
            .sheet(isPresented: $showCoordinateSheet) {
                CoordinateEntrySheet { c in select(c, label: nil, moveCamera: true) }
                    .presentationDetents([.medium])
            }
        }
    }

    // MARK: Search

    private var searchBar: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search places, addresses or paste coordinates", text: $search.query)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit(submitSearchField)
                if !search.query.isEmpty {
                    Button { search.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                }
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            if searchFocused && !search.results.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(search.results, id: \.self) { r in
                        Button { Task { await pick(r) } } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.title).font(.subheadline.weight(.medium))
                                if !r.subtitle.isEmpty { Text(r.subtitle).font(.caption).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 14)
                    }
                }
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.top, 6)
            }
        }
        .padding(.horizontal).padding(.top, 6)
    }

    /// Pressing return: if the text is a coordinate or Maps link, use it directly.
    private func submitSearchField() {
        if let c = try? CoordinateParser.parse(search.query) {
            select(c, label: nil, moveCamera: true)
            search.query = ""; searchFocused = false
        } else if let first = search.results.first {
            Task { await pick(first) }
        }
    }

    private func pick(_ completion: MKLocalSearchCompletion) async {
        searchFocused = false
        guard let item = try? await search.resolve(completion) else { return }
        let c = item.placemark.coordinate
        select(c, label: item.name ?? completion.title, moveCamera: true)
        search.query = ""
    }

    private func select(_ c: CLLocationCoordinate2D, label: String?, moveCamera: Bool = false) {
        switch mode {
        case .teleport:
            selected = c
            selectedLabel = label
            if label == nil { Task { let l = await PlaceSearch.label(for: c); if selected?.latitude == c.latitude { selectedLabel = l } } }
        case .route:
            routePoints.append(c)
        }
        if moveCamera {
            withAnimation { camera = .camera(MapCamera(centerCoordinate: c, distance: 3_000)) }
        }
    }

    // MARK: Bottom panel

    private var bottomPanel: some View {
        VStack(spacing: 12) {
            Picker("Mode", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(controller.isRoutePlaying)

            switch mode {
            case .teleport: teleportPanel
            case .route: routePanel
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal).padding(.bottom, 8)
    }

    @ViewBuilder private var teleportPanel: some View {
        if let s = selected {
            VStack(alignment: .leading, spacing: 8) {
                Text(selectedLabel ?? "Selected point").font(.headline).lineLimit(2)
                CoordinateText(coordinate: s)
                if let from = controller.active?.coordinate ?? controller.probe.latest?.coordinate {
                    let d = Geo.distance(from, s)
                    Text("\(Geo.humanDistance(d)) away · realistic travel ≈ \(Geo.humanDuration(Geo.realisticTravelTime(metres: d)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button {
                        Task { await controller.teleport(to: s, label: selectedLabel) }
                    } label: {
                        Label("Set Location", systemImage: "location.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(controller.busy || controller.backendStatus.phase != .ready)

                    Button {
                        context.insert(SavedPlace(name: selectedLabel ?? s.formatted, latitude: s.latitude, longitude: s.longitude))
                        try? context.save()
                    } label: { Image(systemName: "star") }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Save place")
                }
                .controlSize(.large)
                if controller.backendStatus.phase != .ready {
                    Text("Connect a backend in Settings to apply locations.").font(.caption).foregroundStyle(.orange)
                }
            }
        } else {
            activeSummary
        }
    }

    @ViewBuilder private var activeSummary: some View {
        if let a = controller.active {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(a.label).font(.headline).lineLimit(1)
                    VerificationBadge(verification: controller.verification)
                }
                Spacer()
                Button(role: .destructive) { Task { await controller.clear() } } label: {
                    Label("Reset", systemImage: "location.slash")
                }
                .buttonStyle(.bordered)
                .disabled(controller.busy)
            }
        } else {
            Text("Tap the map, search, or paste coordinates to choose a location.")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var routePanel: some View {
        let plan = RoutePlan(waypoints: routePoints, speed: routePreset.speed)
        VStack(alignment: .leading, spacing: 10) {
            if let p = controller.routeProgress {
                ProgressView(value: p) { Text("Moving along route") }
                Button(role: .destructive) { controller.stopRoute() } label: {
                    Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                Text(routePoints.count < 2 ? "Tap the map to add at least two waypoints." :
                        "\(routePoints.count) points · \(Geo.humanDistance(plan.totalDistance)) · ≈ \(Geo.humanDuration(plan.totalDistance / plan.speed))")
                    .font(.subheadline).foregroundStyle(.secondary)
                Picker("Speed", selection: $routePreset) {
                    ForEach(RoutePlan.Preset.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Button { controller.playRoute(plan) } label: {
                        Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(routePoints.count < 2 || controller.backendStatus.phase != .ready)
                    Button { _ = routePoints.popLast() } label: { Image(systemName: "arrow.uturn.backward") }
                        .buttonStyle(.bordered).disabled(routePoints.isEmpty).accessibilityLabel("Remove last point")
                    Button(role: .destructive) { routePoints.removeAll() } label: { Image(systemName: "trash") }
                        .buttonStyle(.bordered).disabled(routePoints.isEmpty).accessibilityLabel("Clear route")
                }
                .controlSize(.large)
            }
        }
    }
}

private struct SimulatedDot: View {
    @State private var pulse = false
    var body: some View {
        ZStack {
            Circle().fill(.purple.opacity(0.25)).frame(width: pulse ? 54 : 24, height: pulse ? 54 : 24)
            Circle().fill(.purple).stroke(.white, lineWidth: 3).frame(width: 18, height: 18)
        }
        .onAppear { withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulse = true } }
        .accessibilityLabel("Simulated location")
    }
}

struct CoordinateEntrySheet: View {
    var onSubmit: (CLLocationCoordinate2D) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var lat = ""
    @State private var lon = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("46.7712, 23.6236 · DMS · Maps link", text: $text, axis: .vertical)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Paste from clipboard") { text = UIPasteboard.general.string ?? "" }
                } header: { Text("Paste anything") } footer: {
                    Text("Decimal degrees, degrees-minutes-seconds, Google/Apple Maps links and geo: URIs are recognised.")
                }
                Section("Or enter separately") {
                    TextField("Latitude (−90…90)", text: $lat).keyboardType(.numbersAndPunctuation)
                    TextField("Longitude (−180…180)", text: $lon).keyboardType(.numbersAndPunctuation)
                }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            }
            .navigationTitle("Coordinates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Use", action: submit) }
            }
        }
    }

    private func submit() {
        let source = text.isEmpty ? "\(lat), \(lon)" : text
        do { onSubmit(try CoordinateParser.parse(source)); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}
