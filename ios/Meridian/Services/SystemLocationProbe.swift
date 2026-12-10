import Foundation
import CoreLocation
import Observation

/// Reads the location that iOS location services hand to apps.
///
/// This is the app's ground truth: if the coordinate CoreLocation delivers here
/// equals the simulated one, iOS is reporting it system-wide, so every app that
/// reads CoreLocation gets the same raw value. Whether a particular third-party
/// app *accepts* it (server-side checks, IP/Wi-Fi cross-checks, motion
/// plausibility) is a separate question, tested in the Verification Lab.
@Observable
final class SystemLocationProbe: NSObject, CLLocationManagerDelegate {
    private(set) var latest: CLLocation?
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var accuracyAuthorization: CLAccuracyAuthorization = .fullAccuracy
    private(set) var lastError: String?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        authorization = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
    }

    func requestAccess() { manager.requestWhenInUseAuthorization() }

    func start() {
        guard authorization == .authorizedWhenInUse || authorization == .authorizedAlways else {
            requestAccess(); return
        }
        manager.startUpdatingLocation()
    }

    func stop() { manager.stopUpdatingLocation() }

    /// Keeps the app alive in the background while a route is playing, so the
    /// route can keep feeding coordinates. Requires the "location" background mode.
    func setBackgroundKeepAlive(_ on: Bool) {
        manager.allowsBackgroundLocationUpdates = on
        manager.showsBackgroundLocationIndicator = on
        manager.pausesLocationUpdatesAutomatically = !on
        if on { start() }
    }

    // MARK: Derived

    /// Apple documents `isSimulatedBySoftware` as true for on-device software
    /// simulation. In practice reports from developers show it is set for Xcode
    /// debugging sessions but often false for DVT simulation driven from other
    /// hosts. We display it; we never rely on it.
    var simulatedFlag: Bool? { latest?.sourceInformation?.isSimulatedBySoftware }
    var accessoryFlag: Bool? { latest?.sourceInformation?.isProducedByAccessory }

    func distance(to c: CLLocationCoordinate2D) -> CLLocationDistance? {
        latest.map { Geo.distance($0.coordinate, c) }
    }

    // MARK: Delegate

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        authorization = m.authorizationStatus
        accuracyAuthorization = m.accuracyAuthorization
        if authorization == .authorizedWhenInUse || authorization == .authorizedAlways {
            m.startUpdatingLocation()
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        latest = locations.last
        lastError = nil
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        lastError = error.localizedDescription
    }
}
