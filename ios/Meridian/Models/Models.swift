import Foundation
import SwiftData
import CoreLocation

/// A location the user pinned for quick reuse.
@Model
final class SavedPlace {
    var name: String
    var latitude: Double
    var longitude: Double
    var note: String
    var createdAt: Date
    var lastUsedAt: Date?

    init(name: String, latitude: Double, longitude: Double, note: String = "") {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.note = note
        self.createdAt = .now
    }

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

/// Audit log of every command sent to the simulation backend and its outcome.
@Model
final class LocationEvent {
    enum Kind: String, Codable { case set, clear, routeStart, routeStop, verify }

    var kindRaw: String
    var latitude: Double?
    var longitude: Double?
    var label: String
    var backend: String
    var succeeded: Bool
    var detail: String
    var timestamp: Date

    init(kind: Kind, coordinate: CLLocationCoordinate2D?, label: String,
         backend: String, succeeded: Bool, detail: String = "") {
        self.kindRaw = kind.rawValue
        self.latitude = coordinate?.latitude
        self.longitude = coordinate?.longitude
        self.label = label
        self.backend = backend
        self.succeeded = succeeded
        self.detail = detail
        self.timestamp = .now
    }

    var kind: Kind { Kind(rawValue: kindRaw) ?? .set }
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return .init(latitude: latitude, longitude: longitude)
    }
}

/// A manual, user-performed compatibility test of a third-party app.
/// Nothing is ever marked "works" automatically: a third-party app's view of
/// location can only be confirmed by observing that app.
@Model
final class CompatibilityRecord {
    enum Verdict: String, Codable, CaseIterable, Identifiable {
        case unverified, followsSimulated, showsRealLocation, detectedOrBlocked, inconclusive
        var id: String { rawValue }
        var title: String {
            switch self {
            case .unverified: "Unverified"
            case .followsSimulated: "Follows simulated location"
            case .showsRealLocation: "Shows real location"
            case .detectedOrBlocked: "Detected / blocked"
            case .inconclusive: "Inconclusive"
            }
        }
    }

    var appName: String
    var appVersion: String
    var iosVersion: String
    var backend: String
    var verdictRaw: String
    var testedLatitude: Double
    var testedLongitude: Double
    var observation: String
    var testedAt: Date

    init(appName: String, appVersion: String, iosVersion: String, backend: String,
         verdict: Verdict, tested: CLLocationCoordinate2D, observation: String) {
        self.appName = appName
        self.appVersion = appVersion
        self.iosVersion = iosVersion
        self.backend = backend
        self.verdictRaw = verdict.rawValue
        self.testedLatitude = tested.latitude
        self.testedLongitude = tested.longitude
        self.observation = observation
        self.testedAt = .now
    }

    var verdict: Verdict {
        get { Verdict(rawValue: verdictRaw) ?? .unverified }
        set { verdictRaw = newValue.rawValue }
    }
}
