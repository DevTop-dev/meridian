import Foundation
import CoreLocation
import SwiftData
import Observation

/// Single source of truth for simulation state. Views read it; only this type
/// talks to a backend.
@MainActor
@Observable
final class LocationController {

    struct ActiveSimulation: Equatable {
        var coordinate: CLLocationCoordinate2D
        var label: String
        var since: Date
        static func == (l: Self, r: Self) -> Bool {
            l.coordinate.latitude == r.coordinate.latitude && l.coordinate.longitude == r.coordinate.longitude
                && l.label == r.label && l.since == r.since
        }
    }

    /// Result of comparing what we asked for with what CoreLocation reports.
    enum Verification: Equatable {
        case idle
        case waiting(started: Date)
        case confirmed(distance: CLLocationDistance)
        case mismatch(distance: CLLocationDistance)
        case noLocationAccess
    }

    // MARK: State
    private(set) var backendKind: BackendKind
    private(set) var backendStatus: BackendStatus = .disconnected
    private(set) var active: ActiveSimulation?
    private(set) var verification: Verification = .idle
    private(set) var routeProgress: Double?
    private(set) var busy = false
    var lastError: String?

    var companionConfig: CompanionConfig { didSet { persist(); rebuildBackend() } }
    var onDeviceConfig: OnDeviceConfig { didSet { persist(); rebuildBackend() } }

    let probe = SystemLocationProbe()
    @ObservationIgnored private let routePlayer = RoutePlayer()
    @ObservationIgnored private var backend: LocationBackend
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private var verifyTask: Task<Void, Never>?

    /// Distance within which the system-reported location counts as matching.
    /// DVT simulation normally reports the exact coordinate (accuracy ~5 m).
    static let matchTolerance: CLLocationDistance = 30

    init(container: ModelContainer) {
        context = container.mainContext
        let d = UserDefaults.standard
        let kind = d.string(forKey: "backendKind").flatMap(BackendKind.init) ?? .companion
        let comp = d.data(forKey: "companionConfig").flatMap { try? JSONDecoder().decode(CompanionConfig.self, from: $0) } ?? .init()
        let dev = d.data(forKey: "onDeviceConfig").flatMap { try? JSONDecoder().decode(OnDeviceConfig.self, from: $0) } ?? .init()
        backendKind = kind
        companionConfig = comp
        onDeviceConfig = dev
        backend = Self.makeBackend(kind, comp, dev)
        if let data = d.data(forKey: "activeSimulation"),
           let a = try? JSONDecoder().decode(StoredActive.self, from: data) {
            active = .init(coordinate: .init(latitude: a.lat, longitude: a.lon), label: a.label, since: a.since)
        }
    }

    func bootstrap() async {
        probe.start()
        updateKeepAlive()
        if backendKind == .onDevice, let a = active {
            // App was relaunched while a simulation was remembered: rebuild the tunnel and re-apply it.
            await connect()
            try? await backend.setLocation(a.coordinate)
        }
        await refreshStatus()
    }

    // MARK: Backend management

    func selectBackend(_ kind: BackendKind) {
        guard kind != backendKind else { return }
        backendKind = kind
        UserDefaults.standard.set(kind.rawValue, forKey: "backendKind")
        rebuildBackend()
        updateKeepAlive()
    }

    /// Last message from the one-time on-device pairing import (shown in Settings).
    var pairingImportMessage: String?

    func applyPairingURL(_ url: URL) -> Bool {
        if PairingImporter.isImportURL(url) || url.isFileURL {
            Task { await importPairing(from: url) }
            return true
        }
        guard let cfg = CompanionConfig(pairingURL: url) else { return false }
        companionConfig = cfg
        selectBackend(.companion)
        Task { await connect() }
        return true
    }

    /// One-time setup result: the pairing file from the computer arrives via the QR
    /// link or as a file. After that the on-device tunnel needs no computer.
    func importPairing(from url: URL) async {
        do {
            let name = url.isFileURL ? try PairingImporter.importFromFile(url)
                                     : try await PairingImporter.importFromLink(url)
            onDeviceConfig.pairingFileName = name
            selectBackend(.onDevice)
            pairingImportMessage = "Pairing file received. Turn on LocalDevVPN (or WireGuard), then tap Connect."
            await connect()
        } catch {
            pairingImportMessage = error.localizedDescription
            lastError = error.localizedDescription
        }
    }

    func connect() async {
        backendStatus = .init(phase: .connecting)
        do { backendStatus = try await backend.connect(); lastError = nil }
        catch { backendStatus = .init(phase: .error(error.localizedDescription)); lastError = error.localizedDescription }
        reconcileWithHost()
    }

    func refreshStatus() async {
        backendStatus = await backend.status()
        reconcileWithHost()
    }

    /// If the host reports a different (or no) simulated coordinate than we
    /// remember, trust the host – it is closer to the device.
    private func reconcileWithHost() {
        guard backendKind == .companion, backendStatus.phase == .ready else { return }
        if let host = backendStatus.hostSimulatedCoordinate {
            if active.map({ Geo.distance($0.coordinate, host) > 1 }) ?? true {
                setActive(.init(coordinate: host, label: host.formatted, since: .now))
            }
        } else if active != nil {
            setActive(nil)
        }
    }

    // MARK: Commands

    func teleport(to c: CLLocationCoordinate2D, label: String? = nil) async {
        guard CoordinateParser.isValid(c) else { lastError = CoordinateParser.ParseError.outOfRange.localizedDescription; return }
        stopRoute(clear: false)
        busy = true; defer { busy = false }
        let name = label ?? c.formatted
        do {
            try await backend.setLocation(c)
            setActive(.init(coordinate: c, label: name, since: .now))
            log(.set, c, name, ok: true)
            lastError = nil
            beginVerification(target: c)
            if label == nil { Task { self.relabel(await PlaceSearch.label(for: c), for: c) } }
        } catch {
            lastError = error.localizedDescription
            log(.set, c, name, ok: false, detail: error.localizedDescription)
        }
    }

    func clear() async {
        stopRoute(clear: false)
        busy = true; defer { busy = false }
        do {
            try await backend.clearLocation()
            log(.clear, nil, "Real location", ok: true)
            setActive(nil)
            verification = .idle
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            log(.clear, nil, "Real location", ok: false, detail: error.localizedDescription)
        }
    }

    func playRoute(_ plan: RoutePlan) {
        guard plan.waypoints.count >= 2 else { return }
        probe.setBackgroundKeepAlive(true)
        log(.routeStart, plan.waypoints.first, "Route · \(plan.waypoints.count) points · \(Geo.humanDistance(plan.totalDistance))", ok: true)
        routeProgress = 0
        let backend = self.backend
        routePlayer.play(plan,
            onProgress: { [weak self] p, c in
                self?.routeProgress = p
                self?.setActive(.init(coordinate: c, label: "Route \(Int(p * 100))%", since: self?.active?.since ?? .now))
            },
            onFinish: { [weak self] error in
                guard let self else { return }
                self.routeProgress = nil
                self.updateKeepAlive()
                if let error { self.lastError = error.localizedDescription }
                self.log(.routeStop, self.active?.coordinate, "Route finished", ok: error == nil,
                         detail: error?.localizedDescription ?? "")
            },
            send: { c in try await backend.setLocation(c) })
    }

    func stopRoute(clear: Bool = false) {
        guard routePlayer.isPlaying else { return }
        routePlayer.stop()
        routeProgress = nil
        updateKeepAlive()
        log(.routeStop, active?.coordinate, "Route stopped", ok: true)
        if clear { Task { await self.clear() } }
    }

    var isRoutePlaying: Bool { routePlayer.isPlaying }

    /// The on-device tunnel lives inside this app, so the app must keep running
    /// (background location mode) for as long as a location is being simulated.
    private func updateKeepAlive() {
        probe.setBackgroundKeepAlive(routePlayer.isPlaying || (backendKind == .onDevice && active != nil))
    }

    // MARK: Verification

    /// Watches CoreLocation for up to 20 s after a change.
    private func beginVerification(target: CLLocationCoordinate2D) {
        verifyTask?.cancel()
        guard probe.authorization == .authorizedWhenInUse || probe.authorization == .authorizedAlways else {
            verification = .noLocationAccess; probe.requestAccess(); return
        }
        let started = Date()
        verification = .waiting(started: started)
        probe.start()
        verifyTask = Task {
            while !Task.isCancelled, Date().timeIntervalSince(started) < 20 {
                if let loc = probe.latest, loc.timestamp >= started.addingTimeInterval(-1) {
                    let d = Geo.distance(loc.coordinate, target)
                    if d <= Self.matchTolerance {
                        verification = .confirmed(distance: d)
                        log(.verify, loc.coordinate, "CoreLocation matches target", ok: true,
                            detail: String(format: "Δ %.1f m, ±%.0f m", d, loc.horizontalAccuracy))
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled else { return }
            let d = probe.distance(to: target) ?? -1
            verification = .mismatch(distance: d)
            log(.verify, probe.latest?.coordinate, "CoreLocation does not match target", ok: false,
                detail: d >= 0 ? String(format: "Δ %.0f m after 20 s", d) : "no fix")
        }
    }

    func reverify() { if let a = active { beginVerification(target: a.coordinate) } }

    // MARK: Helpers

    private func setActive(_ a: ActiveSimulation?) {
        active = a
        updateKeepAlive()
        let d = UserDefaults.standard
        if let a, let data = try? JSONEncoder().encode(StoredActive(lat: a.coordinate.latitude, lon: a.coordinate.longitude, label: a.label, since: a.since)) {
            d.set(data, forKey: "activeSimulation")
        } else { d.removeObject(forKey: "activeSimulation") }
    }

    private func relabel(_ label: String, for c: CLLocationCoordinate2D) {
        guard let a = active, Geo.distance(a.coordinate, c) < 1, !isRoutePlaying else { return }
        setActive(.init(coordinate: a.coordinate, label: label, since: a.since))
    }

    private func log(_ kind: LocationEvent.Kind, _ c: CLLocationCoordinate2D?, _ label: String, ok: Bool, detail: String = "") {
        context.insert(LocationEvent(kind: kind, coordinate: c, label: label, backend: backendKind.title, succeeded: ok, detail: detail))
        try? context.save()
    }

    private func persist() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(companionConfig), forKey: "companionConfig")
        d.set(try? JSONEncoder().encode(onDeviceConfig), forKey: "onDeviceConfig")
    }

    private func rebuildBackend() {
        routePlayer.stop()
        backend = Self.makeBackend(backendKind, companionConfig, onDeviceConfig)
        backendStatus = .disconnected
    }

    private static func makeBackend(_ k: BackendKind, _ c: CompanionConfig, _ o: OnDeviceConfig) -> LocationBackend {
        switch k {
        case .companion: CompanionBackend(config: c)
        case .onDevice: OnDeviceTunnelBackend(config: o)
        }
    }

    private struct StoredActive: Codable { var lat, lon: Double; var label: String; var since: Date }
}
