import XCTest
import CoreLocation
@testable import Meridian

final class CoordinateParserTests: XCTestCase {
    private func assert(_ input: String, _ lat: Double, _ lon: Double, tol: Double = 1e-4,
                        file: StaticString = #filePath, line: UInt = #line) {
        do {
            let c = try CoordinateParser.parse(input)
            XCTAssertEqual(c.latitude, lat, accuracy: tol, input, file: file, line: line)
            XCTAssertEqual(c.longitude, lon, accuracy: tol, input, file: file, line: line)
        } catch { XCTFail("\(input): \(error)", file: file, line: line) }
    }

    func testDecimal() {
        assert("46.7712, 23.6236", 46.7712, 23.6236)
        assert("46.7712 23.6236", 46.7712, 23.6236)
        assert("-33.8688;151.2093", -33.8688, 151.2093)
        assert("(40.7128, -74.0060)", 40.7128, -74.0060)
    }

    func testDMS() {
        assert(#"46°46'16.3"N 23°37'25.0"E"#, 46.771194, 23.623611)
        assert("40°42′46″N 74°00′22″W", 40.712778, -74.006111)
        assert("N 46° 46.272' E 23° 37.416'", 46.7712, 23.6236)
        assert(#"33°52'08"S 151°12'31"E"#, -33.868889, 151.208611)
    }

    func testURLs() {
        assert("https://www.google.com/maps/place/Cluj/@46.7712,23.6236,13z", 46.7712, 23.6236)
        assert("https://www.google.com/maps/place/X/@46.7,23.6,13z/data=!3m1!4b1!4m6!3m5!3d46.7712!4d23.6236", 46.7712, 23.6236)
        assert("https://maps.google.com/?q=48.8584,2.2945", 48.8584, 2.2945)
        assert("https://maps.apple.com/?ll=51.5007,-0.1246&q=Big%20Ben", 51.5007, -0.1246)
        assert("geo:35.6586,139.7454?z=17", 35.6586, 139.7454)
    }

    func testRejects() {
        XCTAssertThrowsError(try CoordinateParser.parse("hello"))
        XCTAssertThrowsError(try CoordinateParser.parse("95, 10"))
        XCTAssertThrowsError(try CoordinateParser.parse("10, 190"))
        XCTAssertThrowsError(try CoordinateParser.parse(""))
    }
}

final class GeoTests: XCTestCase {
    func testDistanceParisLondon() {
        let paris = CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522)
        let london = CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
        XCTAssertEqual(Geo.distance(paris, london) / 1000, 343.5, accuracy: 2)
    }

    func testInterpolationEndpointsAndMidpoint() {
        let a = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let b = CLLocationCoordinate2D(latitude: 0, longitude: 10)
        XCTAssertEqual(Geo.interpolate(a, b, fraction: 0).longitude, 0, accuracy: 1e-9)
        XCTAssertEqual(Geo.interpolate(a, b, fraction: 1).longitude, 10, accuracy: 1e-9)
        XCTAssertEqual(Geo.interpolate(a, b, fraction: 0.5).longitude, 5, accuracy: 1e-9)
    }

    func testRoutePosition() {
        let plan = RoutePlan(waypoints: [.init(latitude: 0, longitude: 0), .init(latitude: 0, longitude: 1),
                                         .init(latitude: 1, longitude: 1)], speed: 1)
        let leg = Geo.distance(plan.waypoints[0], plan.waypoints[1])
        let p = plan.position(at: leg * 1.5)!
        XCTAssertEqual(p.longitude, 1, accuracy: 1e-6)
        XCTAssertEqual(p.latitude, 0.5, accuracy: 0.01)
    }

    func testPairingURL() {
        let cfg = CompanionConfig(pairingURL: URL(string: "meridian://pair?host=192.168.1.20&port=9000&token=abc&udid=XYZ")!)
        XCTAssertEqual(cfg?.host, "192.168.1.20")
        XCTAssertEqual(cfg?.port, 9000)
        XCTAssertEqual(cfg?.token, "abc")
        XCTAssertEqual(cfg?.udid, "XYZ")
        XCTAssertNil(CompanionConfig(pairingURL: URL(string: "https://example.com")!))
    }
}
