import SwiftUI
import SwiftData
import CoreLocation

/// Records *observed* behaviour of third-party apps. Meridian never claims an
/// app "works": the only evidence is what the user sees in that app while a
/// verified system-wide simulation is active.
struct VerificationLabView: View {
    @Environment(LocationController.self) private var controller
    @Environment(\.modelContext) private var context
    @Query(sort: \CompatibilityRecord.testedAt, order: .reverse) private var records: [CompatibilityRecord]
    @State private var newTestApp: String?

    static let suggestedApps = ["Apple Maps", "Google Maps", "Snapchat", "Bump", "Locator", "Find My", "Life360", "Weather"]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Step 1 · Confirm iOS reports the location").font(.headline)
                        VerificationBadge(verification: controller.verification)
                        Text("Only test third-party apps after this shows a match. Otherwise any result reflects a broken setup, not the app.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Step 2 · Test an app").font(.headline)
                        Text("Force-quit the app, open it, wait 30–60 s, then note what it shows. Where it applies, check what other people see too, using a second device or a friend. Some apps resolve location on their servers and update it for others with a delay.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: { Text("Protocol") }

                Section("Start a test") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(Self.suggestedApps, id: \.self) { app in
                                Button(app) { newTestApp = app }.buttonStyle(.bordered)
                            }
                            Button { newTestApp = "" } label: { Label("Other", systemImage: "plus") }.buttonStyle(.bordered)
                        }
                    }
                    .disabled(controller.active == nil)
                    if controller.active == nil {
                        Text("Set a simulated location first.").font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section("Results matrix") {
                    if records.isEmpty {
                        Text("No observations yet. Every app starts as Unverified.").foregroundStyle(.secondary)
                    }
                    ForEach(summary, id: \.app) { row in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(row.app).font(.body.weight(.medium))
                                Text("\(row.count) test\(row.count == 1 ? "" : "s") · last \(row.last.testedAt.formatted(date: .abbreviated, time: .omitted)) · iOS \(row.last.iosVersion)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VerdictTag(verdict: row.last.verdict)
                        }
                    }
                }

                Section("Log") {
                    ForEach(records) { r in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack { Text("\(r.appName) \(r.appVersion)").font(.subheadline.weight(.medium)); Spacer(); VerdictTag(verdict: r.verdict) }
                            Text("\(r.backend) · iOS \(r.iosVersion) · \(r.testedAt.formatted())").font(.caption).foregroundStyle(.secondary)
                            if !r.observation.isEmpty { Text(r.observation).font(.caption) }
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { context.delete(records[i]) }
                        try? context.save()
                    }
                }

                Section("Export") {
                    ShareLink(item: csv, preview: SharePreview("Meridian compatibility log")) {
                        Label("Share results as CSV", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .navigationTitle("Verification Lab")
            .sheet(item: Binding(get: { newTestApp.map(IdentifiedString.init) }, set: { newTestApp = $0?.value })) { item in
                NewTestSheet(appName: item.value)
            }
        }
    }

    private struct Row { let app: String; let count: Int; let last: CompatibilityRecord }
    private var summary: [Row] {
        Dictionary(grouping: records, by: \.appName)
            .compactMap { app, recs in
                recs.max(by: { a, b in a.testedAt < b.testedAt }).map { Row(app: app, count: recs.count, last: $0) }
            }
            .sorted { $0.app < $1.app }
    }

    private var csv: String {
        var s = "app,app_version,ios,backend,verdict,lat,lon,tested_at,observation\n"
        let iso = ISO8601DateFormatter()
        for r in records {
            let obs = r.observation.replacingOccurrences(of: "\"", with: "\"\"")
            s += "\"\(r.appName)\",\"\(r.appVersion)\",\(r.iosVersion),\"\(r.backend)\",\(r.verdictRaw),\(r.testedLatitude),\(r.testedLongitude),\(iso.string(from: r.testedAt)),\"\(obs)\"\n"
        }
        return s
    }
}

private struct IdentifiedString: Identifiable { let value: String; var id: String { value } }

struct VerdictTag: View {
    let verdict: CompatibilityRecord.Verdict
    var body: some View {
        Text(verdict.title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
    private var color: Color {
        switch verdict {
        case .followsSimulated: .green
        case .showsRealLocation: .orange
        case .detectedOrBlocked: .red
        case .inconclusive, .unverified: .gray
        }
    }
}

private struct NewTestSheet: View {
    @Environment(LocationController.self) private var controller
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State var appName: String
    @State private var appVersion = ""
    @State private var verdict: CompatibilityRecord.Verdict = .inconclusive
    @State private var observation = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("App") {
                    TextField("App name", text: $appName)
                    TextField("App version (Settings › Apps › …)", text: $appVersion)
                }
                Section("Context (captured automatically)") {
                    KeyValueRow(key: "Target", value: controller.active?.coordinate.formatted ?? "-")
                    KeyValueRow(key: "CoreLocation check", value: verificationText)
                    KeyValueRow(key: "Backend", value: controller.backendKind.title)
                    KeyValueRow(key: "iOS", value: UIDevice.current.systemVersion)
                }
                Section("What did you observe?") {
                    Picker("Verdict", selection: $verdict) {
                        ForEach(CompatibilityRecord.Verdict.allCases.filter { $0 != .unverified }) { Text($0.title).tag($0) }
                    }
                    TextField("For example: own map pin moved after ~20 s; friend still saw old position for 5 min", text: $observation, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle("Record observation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(appName.isEmpty || controller.active == nil) }
            }
        }
    }

    private var verificationText: String {
        if case .confirmed = controller.verification { return "Matched" }
        if case .mismatch = controller.verification { return "MISMATCH – fix setup first" }
        return "Not confirmed"
    }

    private func save() {
        guard let target = controller.active?.coordinate else { return }
        var note = observation
        if case .confirmed = controller.verification {} else { note = "[CoreLocation not confirmed] " + note }
        context.insert(CompatibilityRecord(appName: appName, appVersion: appVersion, iosVersion: UIDevice.current.systemVersion,
                                           backend: controller.backendKind.title, verdict: verdict, tested: target, observation: note))
        try? context.save()
        dismiss()
    }
}
