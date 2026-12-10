import Foundation
import CoreLocation

/// Moves the simulated location along a polyline at a constant speed by
/// sending a new coordinate to the backend once per tick. Movement is
/// continuous (great-circle interpolation), not a series of jumps.
struct RoutePlan: Equatable {
    var waypoints: [CLLocationCoordinate2D]
    var speed: CLLocationSpeed       // m/s
    var loop: Bool = false

    static func == (l: RoutePlan, r: RoutePlan) -> Bool {
        l.speed == r.speed && l.loop == r.loop && l.waypoints.count == r.waypoints.count
            && zip(l.waypoints, r.waypoints).allSatisfy { $0.latitude == $1.latitude && $0.longitude == $1.longitude }
    }

    var totalDistance: CLLocationDistance {
        zip(waypoints, waypoints.dropFirst()).reduce(0) { $0 + Geo.distance($1.0, $1.1) }
    }

    /// Position after travelling `d` metres from the start.
    func position(at d: CLLocationDistance) -> CLLocationCoordinate2D? {
        guard let first = waypoints.first else { return nil }
        var remaining = d
        for (a, b) in zip(waypoints, waypoints.dropFirst()) {
            let seg = Geo.distance(a, b)
            if remaining <= seg { return Geo.interpolate(a, b, fraction: seg > 0 ? remaining / seg : 0) }
            remaining -= seg
        }
        return waypoints.last ?? first
    }

    enum Preset: String, CaseIterable, Identifiable {
        case walk, run, cycle, drive
        var id: String { rawValue }
        var speed: CLLocationSpeed {
            switch self { case .walk: 1.4; case .run: 3.0; case .cycle: 5.5; case .drive: 13.9 }
        }
        var title: String {
            switch self { case .walk: "Walk"; case .run: "Run"; case .cycle: "Cycle"; case .drive: "Drive" }
        }
    }
}

@MainActor
final class RoutePlayer {
    private var task: Task<Void, Never>?
    private(set) var progress: Double = 0

    var isPlaying: Bool { task != nil }

    /// - Parameter send: called each tick with the next coordinate. Throwing stops playback.
    func play(_ plan: RoutePlan, tick: TimeInterval = 1.0,
              onProgress: @escaping @MainActor (Double, CLLocationCoordinate2D) -> Void,
              onFinish: @escaping @MainActor (Error?) -> Void,
              send: @escaping (CLLocationCoordinate2D) async throws -> Void) {
        stop()
        let total = plan.totalDistance
        guard total > 0 else { onFinish(nil); return }
        task = Task { [weak self] in
            var travelled: CLLocationDistance = 0
            let start = Date()
            do {
                while !Task.isCancelled {
                    travelled = Date().timeIntervalSince(start) * plan.speed
                    if travelled >= total && !plan.loop { travelled = total }
                    let d = plan.loop ? travelled.truncatingRemainder(dividingBy: total) : travelled
                    guard let p = plan.position(at: d) else { break }
                    try await send(p)
                    self?.progress = d / total
                    onProgress(d / total, p)
                    if travelled >= total && !plan.loop { break }
                    try await Task.sleep(for: .seconds(tick))
                }
                self?.task = nil
                onFinish(nil)
            } catch is CancellationError {
                self?.task = nil
            } catch {
                self?.task = nil
                onFinish(error)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
