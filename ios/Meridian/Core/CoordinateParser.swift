import Foundation
import CoreLocation

/// Parses user-pasted coordinates in the formats people actually paste:
///  - "46.7712, 23.6236" / "46.7712 23.6236" / "46.7712;23.6236"
///  - DMS: 46°46'16.3"N 23°37'25.0"E   (also with ′ ″ or spaces)
///  - Degrees + decimal minutes: N 46° 46.272' E 23° 37.416'
///  - Google Maps URLs (…/@46.77,23.62,15z  …?q=46.77,23.62  …!3d46.77!4d23.62)
///  - Apple Maps URLs (…?ll=46.77,23.62  …&q=… )
///  - geo: URIs (geo:46.77,23.62)
enum CoordinateParser {

    enum ParseError: LocalizedError {
        case unrecognized, outOfRange
        var errorDescription: String? {
            switch self {
            case .unrecognized: "Couldn't recognise coordinates. Try \"46.7712, 23.6236\" or a Maps link."
            case .outOfRange: "Latitude must be between -90 and 90, longitude between -180 and 180."
            }
        }
    }

    static func parse(_ raw: String) throws -> CLLocationCoordinate2D {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw ParseError.unrecognized }

        if let c = fromURL(input) ?? fromDMS(input) ?? fromDecimalPair(input) {
            guard isValid(c) else { throw ParseError.outOfRange }
            return c
        }
        throw ParseError.unrecognized
    }

    static func isValid(_ c: CLLocationCoordinate2D) -> Bool {
        (-90...90).contains(c.latitude) && (-180...180).contains(c.longitude)
            && !(c.latitude.isNaN || c.longitude.isNaN)
    }

    // MARK: URLs

    private static func fromURL(_ s: String) -> CLLocationCoordinate2D? {
        if s.lowercased().hasPrefix("geo:") {
            let body = s.dropFirst(4).split(separator: "?").first.map(String.init) ?? ""
            return fromDecimalPair(body)
        }
        guard s.contains("://") || s.hasPrefix("maps.") || s.contains("google.") else { return nil }

        // Google "!3d<lat>!4d<lon>" (most precise: it is the dropped pin)
        if let lat = firstMatch(#"!3d(-?\d+(?:\.\d+)?)"#, in: s),
           let lon = firstMatch(#"!4d(-?\d+(?:\.\d+)?)"#, in: s),
           let la = Double(lat), let lo = Double(lon) {
            return .init(latitude: la, longitude: lo)
        }
        // Query parameters commonly holding "lat,lon"
        if let comps = URLComponents(string: s) {
            for key in ["ll", "q", "query", "sll", "daddr", "center", "coordinate"] {
                if let v = comps.queryItems?.first(where: { $0.name == key })?.value,
                   let c = fromDecimalPair(v) { return c }
            }
        }
        // Google "/@lat,lon,zoom"
        if let m = firstMatchGroups(#"@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)"#, in: s),
           let la = Double(m[0]), let lo = Double(m[1]) {
            return .init(latitude: la, longitude: lo)
        }
        return nil
    }

    // MARK: Decimal

    private static func fromDecimalPair(_ s: String) -> CLLocationCoordinate2D? {
        let pattern = #"^\s*\(?\s*(-?\d{1,3}(?:\.\d+)?)\s*[,;\s]\s*(-?\d{1,3}(?:\.\d+)?)\s*\)?\s*$"#
        guard let m = firstMatchGroups(pattern, in: s),
              let la = Double(m[0]), let lo = Double(m[1]) else { return nil }
        return .init(latitude: la, longitude: lo)
    }

    // MARK: DMS / DM

    /// Handles both D°M'S"H and D°M.m'H, hemisphere before or after.
    private static func fromDMS(_ s: String) -> CLLocationCoordinate2D? {
        let normalized = s
            .replacingOccurrences(of: "′", with: "'")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "″", with: "\"")
            .replacingOccurrences(of: "''", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .uppercased()
        guard normalized.contains("°") || normalized.range(of: #"[NSEW]"#, options: .regularExpression) != nil
        else { return nil }

        // Hemisphere letters are either all prefixes ("N 46° …") or all suffixes
        // ("46°…N"); choosing one pattern avoids a suffix-pattern grabbing the
        // next value's prefix letter.
        let body = #"(\d{1,3}(?:\.\d+)?)\s*°\s*(?:(\d{1,2}(?:\.\d+)?)\s*'\s*)?(?:(\d{1,2}(?:\.\d+)?)\s*"\s*)?"#
        let prefixStyle = normalized.trimmingCharacters(in: .whitespaces).first.map { "NSEW".contains($0) } ?? false
        let pattern = prefixStyle ? #"([NSEW])\s*"# + body : body + #"([NSEW])?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = normalized as NSString
        let matches = regex.matches(in: normalized, range: NSRange(location: 0, length: ns.length))
        guard matches.count >= 2 else { return nil }

        func value(_ m: NSTextCheckingResult) -> (Double, Character?)? {
            func g(_ i: Int) -> String? {
                let r = m.range(at: i); return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            let o = prefixStyle ? 1 : 0          // group offset
            guard let d = g(1 + o).flatMap(Double.init) else { return nil }
            let mins = g(2 + o).flatMap(Double.init) ?? 0
            let secs = g(3 + o).flatMap(Double.init) ?? 0
            guard mins < 60, secs < 60 else { return nil }
            let hemi = (prefixStyle ? g(1) : g(4)).flatMap(\.first)
            return (d + mins / 60 + secs / 3600, hemi)
        }
        guard let a = value(matches[0]), let b = value(matches[1]) else { return nil }

        var lat = a, lon = b
        if a.1 == "E" || a.1 == "W" || b.1 == "N" || b.1 == "S" { swap(&lat, &lon) }
        let la = (lat.1 == "S" ? -1 : 1) * lat.0
        let lo = (lon.1 == "W" ? -1 : 1) * lon.0
        return .init(latitude: la, longitude: lo)
    }

    // MARK: Regex helpers

    private static func firstMatch(_ pattern: String, in s: String) -> String? {
        firstMatchGroups(pattern, in: s)?.first
    }

    private static func firstMatchGroups(_ pattern: String, in s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).compactMap {
            Range(m.range(at: $0), in: s).map { String(s[$0]) }
        }
    }
}

extension CLLocationCoordinate2D {
    var formatted: String { String(format: "%.6f, %.6f", latitude, longitude) }
}
