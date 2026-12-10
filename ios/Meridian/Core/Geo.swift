import Foundation
import CoreLocation

enum Geo {
    static let earthRadius = 6_371_008.8 // metres (mean)

    /// Great-circle distance in metres (haversine).
    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        let φ1 = a.latitude.radians, φ2 = b.latitude.radians
        let dφ = (b.latitude - a.latitude).radians
        let dλ = (b.longitude - a.longitude).radians
        let h = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// Initial bearing from a to b in degrees (0–360).
    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDirection {
        let φ1 = a.latitude.radians, φ2 = b.latitude.radians
        let dλ = (b.longitude - a.longitude).radians
        let y = sin(dλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(dλ)
        return (atan2(y, x).degrees + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Point at `fraction` (0…1) along the great circle from a to b.
    static func interpolate(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D,
                            fraction f: Double) -> CLLocationCoordinate2D {
        let d = distance(a, b) / earthRadius
        guard d > 1e-12 else { return a }
        let φ1 = a.latitude.radians, λ1 = a.longitude.radians
        let φ2 = b.latitude.radians, λ2 = b.longitude.radians
        let A = sin((1 - f) * d) / sin(d), B = sin(f * d) / sin(d)
        let x = A * cos(φ1) * cos(λ1) + B * cos(φ2) * cos(λ2)
        let y = A * cos(φ1) * sin(λ1) + B * cos(φ2) * sin(λ2)
        let z = A * sin(φ1) + B * sin(φ2)
        return .init(latitude: atan2(z, sqrt(x * x + y * y)).degrees, longitude: atan2(y, x).degrees)
    }

    /// Time it would take to physically travel `metres` at a plausible speed.
    /// Many location-based services flag "impossible travel"; this lets the
    /// dashboard show how long a jump would realistically take.
    static func realisticTravelTime(metres: CLLocationDistance) -> TimeInterval {
        switch metres {
        case ..<2_000:      return metres / 1.4          // walking
        case ..<100_000:    return metres / 22           // ~80 km/h road
        default:            return metres / 250 + 3_600  // flight + 1 h overhead
        }
    }

    static func humanDistance(_ m: CLLocationDistance) -> String {
        let f = MeasurementFormatter()
        f.unitOptions = .naturalScale
        f.numberFormatter.maximumFractionDigits = m < 1000 ? 0 : 1
        return f.string(from: Measurement(value: m, unit: UnitLength.meters))
    }

    static func humanDuration(_ t: TimeInterval) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = t > 86_400 ? [.day, .hour] : [.hour, .minute]
        f.unitsStyle = .abbreviated
        return f.string(from: max(60, t)) ?? "-"
    }
}

private extension Double {
    var radians: Double { self * .pi / 180 }
    var degrees: Double { self * 180 / .pi }
}
