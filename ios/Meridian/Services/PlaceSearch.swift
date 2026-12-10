import Foundation
import MapKit
import Observation

/// Type-ahead place search backed by MapKit (Apple's geocoder, worldwide).
@Observable
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    var query: String = "" {
        didSet {
            if query.isEmpty { results = [] } else { completer.queryFragment = query }
        }
    }
    private(set) var results: [MKLocalSearchCompletion] = []
    private(set) var error: String?

    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func resolve(_ completion: MKLocalSearchCompletion) async throws -> MKMapItem? {
        let response = try await MKLocalSearch(request: .init(completion: completion)).start()
        return response.mapItems.first
    }

    func completerDidUpdateResults(_ c: MKLocalSearchCompleter) {
        results = Array(c.results.prefix(8)); error = nil
    }

    func completer(_ c: MKLocalSearchCompleter, didFailWithError e: Error) {
        error = e.localizedDescription
    }

    /// Human label for a coordinate ("Strada Memorandumului, Cluj-Napoca").
    static func label(for c: CLLocationCoordinate2D) async -> String {
        let placemarks = try? await CLGeocoder().reverseGeocodeLocation(
            CLLocation(latitude: c.latitude, longitude: c.longitude))
        guard let p = placemarks?.first else { return c.formatted }
        return [p.name, p.locality, p.country].compactMap { $0 }.uniqued().joined(separator: ", ")
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] { var s = Set<Element>(); return filter { s.insert($0).inserted } }
}
