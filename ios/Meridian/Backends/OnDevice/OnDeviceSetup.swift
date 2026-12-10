import Foundation

/// Receives the pairing file made once by the computer (pair-iphone-mac.command /
/// pair-iphone-windows.bat), either through the QR link
/// `meridian://import-pairing?url=http://<computer>:<port>/p/<token>` or as a file
/// (AirDrop / Files / "Open in Meridian").
enum PairingImporter {
    static let fileName = "device.mobiledevicepairing"

    /// Keys idevice requires in a lockdown pairing record.
    static let requiredKeys = ["DeviceCertificate", "HostPrivateKey", "HostCertificate",
                               "RootPrivateKey", "RootCertificate", "SystemBUID", "HostID", "WiFiMACAddress"]

    enum ImportError: LocalizedError {
        case notAPairingFile(missing: [String])
        case download(String)
        var errorDescription: String? {
            switch self {
            case .notAPairingFile(let m): "This isn't a pairing file (missing \(m.joined(separator: ", ")))."
            case .download(let s): "Couldn't download the pairing file from the computer: \(s). Same Wi-Fi? Is the pairing window still open?"
            }
        }
    }

    static func isImportURL(_ url: URL) -> Bool {
        url.scheme == "meridian" && url.host() == "import-pairing"
    }

    /// Downloads from the computer's one-time link and stores it.
    static func importFromLink(_ url: URL) async throws -> String {
        guard let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let s = q.first(where: { $0.name == "url" })?.value, let src = URL(string: s),
              src.scheme == "http" || src.scheme == "https" else {
            throw ImportError.download("invalid link")
        }
        var req = URLRequest(url: src, timeoutInterval: 15)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data
        do {
            let (d, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                throw ImportError.download("HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
            }
            data = d
        } catch let e as ImportError { throw e } catch { throw ImportError.download(error.localizedDescription) }
        return try store(data)
    }

    static func importFromFile(_ src: URL) throws -> String {
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        return try store(Data(contentsOf: src))
    }

    /// Validates and saves; returns the stored file name.
    static func store(_ data: Data) throws -> String {
        let obj = try? PropertyListSerialization.propertyList(from: data, format: nil)
        let dict = obj as? [String: Any] ?? [:]
        let missing = requiredKeys.filter { dict[$0] == nil }
        guard missing.isEmpty else { throw ImportError.notAPairingFile(missing: missing) }
        let dst = OnDeviceConfig.pairingDirectory.appending(path: fileName)
        try data.write(to: dst, options: [.atomic, .completeFileProtection])
        return fileName
    }
}

/// Apple's personalized Developer Disk Image (iOS 17+). The developer services
/// that location simulation uses only exist while it is mounted, and iOS unmounts
/// it on every restart, so Meridian keeps a copy and mounts it when needed.
/// Apple signs each mount for this exact device online, so mounting needs internet.
enum DDIManager {
    static let base = "https://github.com/doronz88/DeveloperDiskImage/raw/refs/heads/main/PersonalizedImages/Xcode_iOS_DDI_Personalized/"
    static let files = ["Image.dmg", "Image.dmg.trustcache", "BuildManifest.plist"]

    static var directory: URL {
        let dir = URL.applicationSupportDirectory.appending(path: "DDI", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func path(_ name: String) -> String { directory.appending(path: name).path }

    static var isDownloaded: Bool {
        files.allSatisfy { name in
            let size = (try? FileManager.default.attributesOfItem(atPath: path(name))[.size] as? Int) ?? 0
            return size > 512 // a Git LFS pointer is ~130 bytes; reject those
        }
    }

    /// Downloads the three files once (~20 MB).
    static func ensureDownloaded() async throws {
        if isDownloaded { return }
        for name in files {
            guard let url = URL(string: base + name) else { continue }
            let (tmp, resp) = try await URLSession.shared.download(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                throw BackendError.unreachable("Developer Disk Image download failed (\(name))")
            }
            let dst = directory.appending(path: name)
            try? FileManager.default.removeItem(at: dst)
            try FileManager.default.moveItem(at: tmp, to: dst)
        }
        guard isDownloaded else { throw BackendError.unreachable("Developer Disk Image download was incomplete") }
    }
}

enum LocalDevVPN {
    /// App Store page of LocalDevVPN (provides the 10.7.0.1 loopback route).
    static let storeURL = URL(string: "itms-apps://apps.apple.com/app/id6755608044")!
}

/// Fallback where LocalDevVPN isn't sold (e.g. some App Store regions): the official
/// WireGuard app with a loopback-only profile (the one SideStore publishes). It routes
/// only 10.7.0.1 back into this iPhone, same as LocalDevVPN, but works on Wi-Fi only.
enum WireGuardLoopback {
    static let storeURL = URL(string: "itms-apps://apps.apple.com/app/id1441195209")!
    static let config = """
    [Interface]
    PrivateKey = AIIeeUDvk3NeAFJ9BWCQvPJize/9WZibMnGJ/0rt5k4=
    Address = 10.7.0.10/24

    [Peer]
    PublicKey = kHDoekeYhBvfW9a9UQ+UCmpbG423eejTjcjW+DT+JF0=
    AllowedIPs = 10.7.0.1/32
    Endpoint = 127.0.0.1:51820
    PersistentKeepalive = 25

    """

    /// The profile as a file, for the share sheet ("WireGuard" appears there).
    static var configFile: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Meridian.conf")
        try? config.data(using: .utf8)?.write(to: url, options: .atomic)
        return url
    }
}
