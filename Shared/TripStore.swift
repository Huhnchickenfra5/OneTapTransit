import Foundation
import CoreLocation

/// Loads the plan: your location, then MVG for every stop at once (one request each).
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
        guard !stops.isEmpty else {
            status = .failed("No stops are set. Sign the app again with tools/package.py.")
            return
        }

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
        let start = Date()
        let client = self.client
        async let nearbyAnswer = NearbyLoader.load(latitude: latitude, longitude: longitude, client: client)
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

        let results = stops.compactMap { byId[$0.id] }
        let nearbyResult = await nearbyAnswer
        if nearbyResult.board != nil || nearby == nil {
            nearby = nearbyResult
        }
        if results.allSatisfy({ $0.error != nil }) {
            status = .failed(results.first?.error ?? "No connection to MVG.")
            return
        }
        plan = Planner.plan(results, now: Date())
        updated = Date()
        status = .ready
    }

    /// The board of any station (opened from "Other stations nearby").
    func board(for station: Station) async -> Board {
        await NearbyLoader.board(for: station, client: client)
    }
}
