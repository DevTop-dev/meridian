import Foundation
import CoreLocation

struct OnDeviceConfig: Codable, Equatable {
    /// LocalDevVPN's loopback address.
    var tunnelHost: String = "10.7.0.1"
    /// File name of the imported pairing file inside Application Support.
    var pairingFileName: String? = nil

    static var pairingDirectory: URL {
        let dir = URL.applicationSupportDirectory.appending(path: "Pairing", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var pairingFileURL: URL? {
        pairingFileName.map { Self.pairingDirectory.appending(path: $0) }
    }
}

/// No computer after setup: talks to this iPhone's own developer services through
/// LocalDevVPN's loopback route, authenticated with the pairing file that was
/// exported once from a computer. All shim calls run on one serial queue.
final class OnDeviceTunnelBackend: LocationBackend {
    let kind: BackendKind = .onDevice
    private let config: OnDeviceConfig
    private let queue = DispatchQueue(label: "meridian.ondevice")
    private var ddiMounted: Bool?

    init(config: OnDeviceConfig) { self.config = config }

    func connect() async throws -> BackendStatus {
        #if MERIDIAN_IDEVICE
        guard let url = config.pairingFileURL, FileManager.default.fileExists(atPath: url.path) else {
            throw BackendError.notConfigured("no pairing file yet. Run the one-time pairing on a computer (Settings explains how).")
        }
        let host = config.tunnelHost
        // 1. Developer Disk Image (unmounted after every restart)
        try await DDIManager.ensureDownloaded()
        let rc = try await callRC { err in
            mrd_mount_ddi(url.path, host, DDIManager.path("Image.dmg"),
                          DDIManager.path("Image.dmg.trustcache"), DDIManager.path("BuildManifest.plist"), err)
        }
        ddiMounted = rc >= 0
        // 2. Tunnel + developer services
        try await call { err in mrd_connect(url.path, host, err) }
        return readyStatus
        #else
        throw BackendError.notBuiltIn
        #endif
    }

    func status() async -> BackendStatus {
        #if MERIDIAN_IDEVICE
        let alive = await withCheckedContinuation { c in queue.async { c.resume(returning: mrd_is_connected() == 1) } }
        return alive ? readyStatus : BackendStatus(phase: .disconnected, detail: "Turn on LocalDevVPN (or WireGuard), then Connect.")
        #else
        return BackendStatus(phase: .error(BackendError.notBuiltIn.localizedDescription))
        #endif
    }

    func setLocation(_ c: CLLocationCoordinate2D) async throws {
        #if MERIDIAN_IDEVICE
        try await ensureConnected()
        try await call { err in mrd_location_set(c.latitude, c.longitude, err) }
        #else
        throw BackendError.notBuiltIn
        #endif
    }

    func clearLocation() async throws {
        #if MERIDIAN_IDEVICE
        try await ensureConnected()
        try await call { err in mrd_location_clear(err) }
        #else
        throw BackendError.notBuiltIn
        #endif
    }

    #if MERIDIAN_IDEVICE
    private var readyStatus: BackendStatus {
        BackendStatus(phase: .ready, deviceName: UIDeviceInfo.name, iosVersion: UIDeviceInfo.systemVersion,
                      developerModeEnabled: true, ddiMounted: ddiMounted ?? true,
                      detail: "On-device tunnel via loopback VPN (\(config.tunnelHost))")
    }

    /// Reconnects transparently (e.g. after the VPN dropped or the phone restarted).
    private func ensureConnected() async throws {
        let alive = await withCheckedContinuation { c in queue.async { c.resume(returning: mrd_is_connected() == 1) } }
        if !alive { _ = try await connect() }
    }

    private func call(_ body: @escaping (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32) async throws {
        _ = try await callRC(body)
    }

    private func callRC(_ body: @escaping (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32) async throws -> Int32 {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int32, Error>) in
            queue.async {
                var err: UnsafeMutablePointer<CChar>? = nil
                let rc = body(&err)
                if rc >= 0 { cont.resume(returning: rc) }
                else {
                    let msg = err.map { String(cString: $0) } ?? "code \(rc)"
                    if let err { mrd_free_string(err) }
                    cont.resume(throwing: BackendError.deviceRejected(msg))
                }
            }
        }
    }
    #endif
}

enum UIDeviceInfo {
    static var name: String { ProcessInfo.processInfo.hostName }
    static var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
}
