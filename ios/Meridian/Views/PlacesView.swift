import SwiftUI
import SwiftData

struct PlacesView: View {
    @Environment(LocationController.self) private var controller
    @Environment(\.modelContext) private var context
    @Query(sort: \SavedPlace.createdAt, order: .reverse) private var places: [SavedPlace]
    @State private var filter = ""
    @State private var editing: SavedPlace?

    private var filtered: [SavedPlace] {
        filter.isEmpty ? places : places.filter { $0.name.localizedCaseInsensitiveContains(filter) || $0.note.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        NavigationStack {
            List {
                if places.isEmpty {
                    ContentUnavailableView("No saved places", systemImage: "star",
                                           description: Text("Select a point on the map and tap the star to save it."))
                }
                ForEach(filtered) { p in
                    Button { apply(p) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                            CoordinateText(coordinate: p.coordinate).foregroundStyle(.secondary)
                            if !p.note.isEmpty { Text(p.note).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .disabled(controller.backendStatus.phase != .ready)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { context.delete(p); try? context.save() } label: { Label("Delete", systemImage: "trash") }
                        Button { editing = p } label: { Label("Edit", systemImage: "pencil") }.tint(.indigo)
                    }
                    .contextMenu {
                        Button { UIPasteboard.general.string = p.coordinate.formatted } label: { Label("Copy coordinates", systemImage: "doc.on.doc") }
                        Button { editing = p } label: { Label("Edit", systemImage: "pencil") }
                    }
                }
            }
            .searchable(text: $filter)
            .navigationTitle("Places")
            .sheet(item: $editing) { p in EditPlaceSheet(place: p) }
        }
    }

    private func apply(_ p: SavedPlace) {
        p.lastUsedAt = .now
        Task { await controller.teleport(to: p.coordinate, label: p.name) }
    }
}

private struct EditPlaceSheet: View {
    @Bindable var place: SavedPlace
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $place.name)
                TextField("Note", text: $place.note, axis: .vertical)
                Section("Coordinates") { CoordinateText(coordinate: place.coordinate) }
            }
            .navigationTitle("Edit place")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
