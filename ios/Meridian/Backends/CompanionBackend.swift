import Foundation
import CoreLocation

/// Talks to `companion/meridian_companion.py` over the local network.
///
/// Wire protocol (JSON over HTTP, bearer token):
///   GET    /v1/status            -> StatusDTO
///   POST   /v1/location {lat,lon} -> StatusDTO
///   DELETE /v1/location          -> StatusDTO
struct CompanionConfig: Codable, Equatable {
    var host: String = ""
    var port: Int = 8765
    var token: String = ""
    /// UDID of the target device if the host has several attached.
    var udid: String = ""

    var isComplete: Bool { !host.isEmpty && !token.isEmpty && (1...65535).contains(port) }

    var baseURL: URL? {
        let h = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host // IPv6 literal
        return URL(string: "http://\(h):\(port)")
    }

    /// Accepts the pairing link printed by the companion:
    /// meridian://pair?host=192.168.1.20&port=8765&token=…&udid=…
    init?(pairingURL url: URL) {
        guard url.scheme == "meridian", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func v(_ k: String) -> String? { items.first { $0.name == k }?.value }
        guard let host = v("host"), let token = v("token") else { return nil }
        self.host = host
        self.token = token
        self.port = v("port").flatMap(Int.init) ?? 8765
        self.udid = v("udid") ?? ""
    }

    init() {}
}

final class CompanionBackend: LocationBackend {
    let kind: BackendKind = .companion
    private let config: CompanionConfig
    private let session: URLSession

    init(config: CompanionConfig) {
        self.config = config
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.waitsForConnectivity = false
        self.session = URLSession(configuration: c)
    }

    private struct StatusDTO: Decodable {
        let ok: Bool
        let device_name: String?
        let ios_version: String?
        let developer_mode: Bool?
        let ddi_mounted: Bool?
        let tunnel: String?
        let simulated: [Double]?
        let error: String?
    }

    func connect() async throws -> BackendStatus {
        try await send("GET", "/v1/status", body: nil)
    }

    func status() async -> BackendStatus {
        do { return try await send("GET", "/v1/status", body: nil) }
        catch { return BackendStatus(phase: .error(error.localizedDescription)) }
    }

    func setLocation(_ c: CLLocationCoordinate2D) async throws {
        let s = try await send("POST", "/v1/location", body: ["lat": c.latitude, "lon": c.longitude])
        if case .error(let msg) = s.phase { throw BackendError.deviceRejected(msg) }
    }

    func clearLocation() async throws {
        let s = try await send("DELETE", "/v1/location", body: nil)
        if case .error(let msg) = s.phase { throw BackendError.deviceRejected(msg) }
    }

    @discardableResult
    private func send(_ method: String, _ path: String, body: [String: Double]?) async throws -> BackendStatus {
        guard config.isComplete, let base = config.baseURL else {
            throw BackendError.notConfigured("companion host and token")
        }
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !config.udid.isEmpty { comps.queryItems = [.init(name: "udid", value: config.udid)] }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: req) }
        catch { throw BackendError.unreachable(error.localizedDescription) }

        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw BackendError.unauthorized }
        guard let dto = try? JSONDecoder().decode(StatusDTO.self, from: data) else {
            throw BackendError.unreachable("unexpected response (HTTP \(code))")
        }
        var status = BackendStatus(
            phase: dto.ok ? .ready : .error(dto.error ?? "HTTP \(code)"),
            deviceName: dto.device_name,
            iosVersion: dto.ios_version,
            developerModeEnabled: dto.developer_mode,
            ddiMounted: dto.ddi_mounted,
            detail: dto.tunnel.map { "Tunnel: \($0)" })
        if let s = dto.simulated, s.count == 2 {
            status.hostSimulatedCoordinate = .init(latitude: s[0], longitude: s[1])
        }
        return status
    }
}
