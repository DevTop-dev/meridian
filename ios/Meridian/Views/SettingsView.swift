import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(LocationController.self) private var controller
    @State private var showImporter = false
    @State private var pairingLink = ""
    @State private var importMessage: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var controller = controller
        NavigationStack {
            Form {
                Section {
                    Picker("Backend", selection: Binding(get: { controller.backendKind }, set: { controller.selectBackend($0) })) {
                        ForEach(BackendKind.allCases) { Text($0.title).tag($0) }
                    }
                    Text(controller.backendKind.summary).font(.caption).foregroundStyle(.secondary)
                } header: { Text("How Meridian reaches iOS location services") }

                switch controller.backendKind {
                case .companion: companionSection
                case .onDevice: onDeviceSection
                }

                Section {
                    Button { Task { await controller.connect() } } label: {
                        HStack { Label("Connect / test", systemImage: "bolt.horizontal"); Spacer(); StatusPill(status: controller.backendStatus) }
                    }
                    if case .error(let msg) = controller.backendStatus.phase {
                        Text(msg).font(.footnote).foregroundStyle(.red)
                    }
                }

                Section("Requirements checklist") {
                    Requirement(title: "Developer Mode on", detail: "Settings › Privacy & Security › Developer Mode. Requires restart.",
                                ok: controller.backendStatus.developerModeEnabled)
                    Requirement(title: "Developer Disk Image mounted", detail: "Mounted automatically by the companion or tunnel; resets on reboot.",
                                ok: controller.backendStatus.ddiMounted)
                    Requirement(title: "Location access for Meridian", detail: "Needed only for verification.",
                                ok: controller.probe.authorization == .authorizedWhenInUse || controller.probe.authorization == .authorizedAlways)
                    Requirement(title: "Precise Location", detail: "Improves verification accuracy.",
                                ok: controller.probe.accuracyAuthorization == .fullAccuracy)
                }

                Section("Limits you should know") {
                    NavigationLink("What this can and cannot do") { LimitationsView() }
                }
            }
            .navigationTitle("Settings")
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [UTType("com.devtop.meridian.pairing") ?? .data, .propertyList, .xml, .data]) { result in
                importPairing(result)
            }
        }
    }

    // MARK: Companion

    @ViewBuilder private var companionSection: some View {
        @Bindable var controller = controller
        Section {
            TextField("Paste pairing link (meridian://pair?…)", text: $pairingLink)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .onSubmit(applyLink)
            Button("Apply pairing link", action: applyLink).disabled(pairingLink.isEmpty)
        } header: { Text("Pair with companion") } footer: {
            Text("Double-click start-mac.command or start-windows.bat on your computer. It prints a pairing link and QR code. Scan the QR code with the Camera app, or paste the link here.")
        }
        Section("Manual") {
            TextField("Host (e.g. 192.168.1.20)", text: $controller.companionConfig.host)
                .autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.URL)
            TextField("Port", value: $controller.companionConfig.port, format: .number.grouping(.never)).keyboardType(.numberPad)
            SecureField("Access token", text: $controller.companionConfig.token)
            TextField("Device UDID (optional)", text: $controller.companionConfig.udid)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
        }
    }

    private func applyLink() {
        guard let url = URL(string: pairingLink.trimmingCharacters(in: .whitespacesAndNewlines)),
              controller.applyPairingURL(url) else { importMessage = "That isn't a valid Meridian pairing link."; return }
        pairingLink = ""
    }

    // MARK: On-device

    @ViewBuilder private var onDeviceSection: some View {
        @Bindable var controller = controller
        Section {
            SetupStep(n: 1, title: "Pair once on any computer",
                      detail: "Mac or Windows, yours or a friend's. Plug this iPhone in, open Meridian Desktop and press \"Start one-time pairing\". Scan the QR code it shows: Meridian receives the pairing file. The computer is not needed after this.",
                      done: controller.onDeviceConfig.pairingFileName != nil)
            SetupStep(n: 2, title: "Install LocalDevVPN",
                      detail: "Free App Store app. It only routes 10.7.0.1 back into this iPhone so Meridian can reach its developer services. It does not send your traffic anywhere and does not change location by itself.",
                      done: nil)
            Button { openURL(LocalDevVPN.storeURL) } label: { Label("Get LocalDevVPN", systemImage: "arrow.down.app") }
            DisclosureGroup("LocalDevVPN not available in your region?") {
                Text("Use the free WireGuard app instead. Install it, then add Meridian's loopback profile: tap \"Add profile to WireGuard\" and pick WireGuard in the share sheet. It also only routes 10.7.0.1 back into this iPhone. Limitation: WireGuard's loopback works on Wi-Fi only, not on mobile data.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button { openURL(WireGuardLoopback.storeURL) } label: { Label("Get WireGuard", systemImage: "arrow.down.app") }
                ShareLink(item: WireGuardLoopback.configFile) { Label("Add profile to WireGuard", systemImage: "square.and.arrow.up") }
            }
            SetupStep(n: 3, title: "Turn LocalDevVPN (or WireGuard) on, then tap Connect",
                      detail: "The first connect downloads Apple's Developer Disk Image (about 20 MB) and mounts it; after an iPhone restart Meridian mounts it again automatically (needs internet).",
                      done: controller.backendStatus.phase == .ready)
        } header: { Text("Set up – no computer after this") }

        Section {
            HStack {
                Text("Pairing file")
                Spacer()
                Text(controller.onDeviceConfig.pairingFileName == nil ? "None" : "Imported")
                    .foregroundStyle(.secondary)
            }
            Button("Import pairing file from Files…") { showImporter = true }
            if let msg = importMessage ?? controller.pairingImportMessage {
                Text(msg).font(.footnote).foregroundStyle(.secondary)
            }
            TextField("Loopback tunnel address", text: $controller.onDeviceConfig.tunnelHost)
                .autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.numbersAndPunctuation)
        } header: { Text("On-device tunnel") } footer: {
            Text("Keep Meridian running while a location is active: it stays alive in the background (blue location indicator) and re-sends the location every few seconds. If iOS closes the app, the iPhone returns to its real location; open Meridian and it is re-applied. The pairing file gives developer access to this iPhone – don't share it. Re-pair if you reset the iPhone or tap \"Reset Location & Privacy\". iOS 26.4 and later use a newer pairing method that this build does not support yet.")
        }
    }

    private func importPairing(_ result: Result<URL, Error>) {
        do {
            let name = try PairingImporter.importFromFile(try result.get())
            controller.onDeviceConfig.pairingFileName = name
            importMessage = "Pairing file imported."
        } catch {
            importMessage = "Import failed: \(error.localizedDescription)"
        }
    }
}

private struct SetupStep: View {
    let n: Int
    let title: String
    let detail: String
    let done: Bool?
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done == true ? Color.green : Color.accentColor.opacity(0.2)).frame(width: 26, height: 26)
                if done == true { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
                else { Text("\(n)").font(.caption.bold()) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct Requirement: View {
    let title: String
    let detail: String
    let ok: Bool?
    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: ok == true ? "checkmark.circle.fill" : ok == false ? "xmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok == true ? .green : ok == false ? .red : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct LimitationsView: View {
    var body: some View {
        List {
            Section("What changes") {
                Text("Meridian drives Apple's developer location-simulation service. While it's active, iOS location services (CoreLocation, and MapKit's user location) report the chosen coordinate to every app that asks, not only to Meridian. The Dashboard checks this by reading CoreLocation itself.")
            }
            Section("What does not change") {
                Text("Your IP address, carrier/cell information, Wi-Fi network names, time zone, and region settings. Apps and their servers can compare these with GPS.")
                Text("Location history that has already been uploaded somewhere.")
            }
            Section("Third-party apps") {
                Text("Apps can reject or flag simulated locations. They can use server-side plausibility checks (impossible travel speed), compare IP geolocation, or detect Developer Mode. Using a simulated location may break an app's terms of service and can lead to account restrictions. Meridian records what you observe in each app and never assumes an app is compatible.")
            }
            Section("Persistence") {
                Text("Simulation lasts until it's cleared or the device restarts. If a session drops, the last coordinate may stay. Use Reset or Force reset. As a last resort, restart the iPhone, or switch Location Services off and on.")
            }
            Section("Why not a VPN or a profile?") {
                Text("A VPN only changes the network path and your apparent IP address. Configuration and MDM profiles have no payload that sets GPS coordinates. LocalDevVPN is used only as a loopback transport to the device's own developer services.")
            }
        }
        .navigationTitle("Limits")
    }
}
