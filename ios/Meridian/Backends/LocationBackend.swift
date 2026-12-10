import Foundation
import CoreLocation

/// The only mechanism (without a jailbreak) that changes the location iOS itself
/// reports to every app is Apple's developer location-simulation service
/// (DVT `com.apple.instruments.server.services.LocationSimulation`, reached over
/// a trusted RemoteServiceDiscovery tunnel on iOS 17+). Each backend is a
/// different *transport* to that same service. No backend fakes location
/// inside this app only.
protocol LocationBackend: AnyObject {
    var kind: BackendKind { get }
    /// Establish (or re-establish) the transport and return what we learned.
    func connect() async throws -> BackendStatus
    /// Lightweight health check.
    func status() async -> BackendStatus
    /// Ask iOS to report `coordinate` system-wide.
    func setLocation(_ coordinate: CLLocationCoordinate2D) async throws
    /// Stop simulation; iOS returns to real GNSS/Wi-Fi positioning.
    func clearLocation() async throws
}

enum BackendKind: String, CaseIterable, Identifiable, Codable {
    case companion, onDevice
    var id: String { rawValue }
    var title: String {
        switch self {
        case .companion: "Companion (Mac / PC)"
        case .onDevice: "On-device tunnel"
        }
    }
    var summary: String {
        switch self {
        case .companion:
            "A small service on your computer holds the developer tunnel to this iPhone (USB or Wi-Fi) and forwards commands from this app. Most reliable."
        case .onDevice:
            "The app talks to the iPhone's own developer services through a loopback VPN (LocalDevVPN) and a pairing file. No computer after setup. Advanced."
        }
    }
}

struct BackendStatus: Equatable {
    enum Phase: Equatable { case disconnected, connecting, ready, error(String) }
    var phase: Phase
    var deviceName: String? = nil
    var iosVersion: String? = nil
    var developerModeEnabled: Bool? = nil
    var ddiMounted: Bool? = nil
    /// The coordinate the host believes is being simulated (companion only).
    var hostSimulatedCoordinate: CLLocationCoordinate2D? = nil
    var detail: String? = nil

    static let disconnected = BackendStatus(phase: .disconnected)

    static func == (l: BackendStatus, r: BackendStatus) -> Bool {
        l.phase == r.phase && l.deviceName == r.deviceName && l.iosVersion == r.iosVersion
            && l.developerModeEnabled == r.developerModeEnabled && l.ddiMounted == r.ddiMounted
            && l.hostSimulatedCoordinate?.latitude == r.hostSimulatedCoordinate?.latitude
            && l.hostSimulatedCoordinate?.longitude == r.hostSimulatedCoordinate?.longitude
            && l.detail == r.detail
    }
}

enum BackendError: LocalizedError {
    case notConfigured(String)
    case unreachable(String)
    case unauthorized
    case deviceRejected(String)
    case notBuiltIn

    var errorDescription: String? {
        switch self {
        case .notConfigured(let s): "Not configured: \(s)"
        case .unreachable(let s): "Can't reach backend: \(s)"
        case .unauthorized: "The companion rejected the access token. Re-pair from Settings."
        case .deviceRejected(let s): "The device refused the request: \(s)"
        case .notBuiltIn: "This build doesn't include the on-device tunnel library. See docs/ON_DEVICE_BACKEND.md."
        }
    }
}
