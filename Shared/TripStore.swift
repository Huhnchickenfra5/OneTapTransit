import Foundation
import CoreLocation

/// Loads both pages: your location, then MVG for the closest stations' boards and every stop's routes at once.
@MainActor
final class TripStore: ObservableObject {
    enum Status: Equatable {
        case idle, locating, loading, ready
        case failed(String)

        var failureMessage: String? {
            if case .failed(let message) = self { return message }
            return nil
        }
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var plan: Plan?
    @Published private(set) var nearby: NearbyState?
    @Published private(set) var updated: Date?

    private let locator = LocationProvider()
    private let client = MVGClient()
    private var job: Task<Void, Never>?

    var isBusy: Bool { status == .locating || status == .loading }

    /// Called when the app opens or comes back: reloads unless the answer is under 45 s old.
    func refreshIfStale() {
        if let updated, plan != nil, Date().timeIntervalSince(updated) < 45 { return }
        refresh()
    }

    func refresh() {
        if isBusy { return }
        job = Task { await load() }
    }

    private func load() async {
        let stops = AppConfig.destinations
        status = .locating
        let here: CLLocation
        do {
            here = try await locator.current()
        } catch {
            status = .failed(error.localizedDescription)
            return
        }

        status = .loading
        let latitude = here.coordinate.latitude
        let longitude = here.coordinate.longitude
        let client = self.client
        // Both start now; the nearby boards (the first page) show as soon as they arrive.
        async let tripResults = TripLoader.load(stops, latitude: latitude, longitude: longitude, at: Date(), client: client)
        let nearbyResult = await NearbyLoader.load(latitude: latitude, longitude: longitude,
                                                   pinnedId: stops.first?.id, client: client)
        if !nearbyResult.boards.isEmpty || nearby == nil {
            nearby = nearbyResult
        }

        let results = await tripResults
        guard !stops.isEmpty else {
            status = .failed("No stops are set. Sign the app again with tools/package.py.")
            return
        }
        if results.allSatisfy({ $0.error != nil }) {
            status = .failed(results.first?.error ?? "No connection to MVG.")
            return
        }
        plan = Planner.plan(results, now: Date())
        updated = Date()
        status = .ready
    }
}

/// One MVG route request per stop, all at once; results keep the configured order.
enum TripLoader {
    static func load(_ stops: [Destination], latitude: Double, longitude: Double, at start: Date, client: MVGClient) async -> [StopResult] {
        var byId: [String: StopResult] = [:]
        await withTaskGroup(of: StopResult.self) { group in
            for stop in stops {
                group.addTask {
                    do {
                        let routes = try await client.routes(latitude: latitude, longitude: longitude, to: stop.id, at: start)
                        return StopResult(destination: stop, trips: Planner.trips(from: routes, to: stop), error: nil)
                    } catch {
                        return StopResult(destination: stop, trips: [], error: error.localizedDescription)
                    }
                }
            }
            for await result in group {
                byId[result.id] = result
            }
        }
        return stops.compactMap { byId[$0.id] }
    }
}
