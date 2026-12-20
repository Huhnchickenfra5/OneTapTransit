import Foundation

/// One part of a trip: a ride or a walk. Times include MVG's live delays where it has them.
struct Leg: Identifiable, Sendable {
    let id: Int
    let mode: String
    let label: String
    let direction: String
    let fromName: String
    let toName: String
    let platform: String?
    let plannedDeparture: Date
    let plannedArrival: Date
    let departureDelay: Int
    let arrivalDelay: Int
    let realTime: Bool
    let cancelled: Bool
    let meters: Int

    var isWalk: Bool { mode == "PEDESTRIAN" }
    var departure: Date { plannedDeparture.addingTimeInterval(Double(departureDelay) * 60) }
    var arrival: Date { plannedArrival.addingTimeInterval(Double(arrivalDelay) * 60) }
    var minutes: Int { max(0, Int((plannedArrival.timeIntervalSince(plannedDeparture) / 60).rounded())) }
}

struct Trip: Identifiable, Sendable {
    let id: String
    let destination: Destination
    let legs: [Leg]
    /// When to start walking from where you are (follows the first ride's delay).
    let leave: Date
    /// Arrival at the stop (follows the last ride's delay).
    let arrive: Date
    /// Walking at the end of the trip, after the last ride.
    let finalWalkMinutes: Int
    let cancelled: Bool

    var rides: [Leg] { legs.filter { !$0.isWalk } }
    var firstRide: Leg? { legs.first { !$0.isWalk } }
    var changes: Int { max(0, rides.count - 1) }
    var minutes: Int { max(0, Int((arrive.timeIntervalSince(leave) / 60).rounded())) }
    var isLive: Bool { legs.contains { !$0.isWalk && $0.realTime } }
    /// Estimated arrival at the final address (stop arrival plus the walk from the stop).
    var eta: Date { arrive.addingTimeInterval(Double(destination.walkMinutes) * 60) }
}

/// The answer for one stop.
struct StopResult: Identifiable, Sendable {
    let destination: Destination
    let trips: [Trip]       // sorted by leave time
    let error: String?
    var id: String { destination.id }
}

/// What the screen shows: the chosen trip, and every stop's answer.
struct Plan: Sendable {
    let stops: [StopResult]
    let chosen: Trip?
    let chosenStop: StopResult?
    /// The base stop (first in the list) had no service soon, so a fallback stop was used.
    let usedFallback: Bool
    /// No stop had service soon; the chosen trip is simply the earliest arrival at the final address.
    let nothingSoon: Bool
    let made: Date
}

enum Planner {
    static func trips(from routes: [MVGRoute], to destination: Destination) -> [Trip] {
        var trips: [Trip] = []
        for (index, route) in routes.enumerated() {
            var legs: [Leg] = []
            for (n, part) in route.parts.enumerated() {
                guard let dep = part.from.planned, let arr = part.to.planned else {
                    legs = []
                    break
                }
                legs.append(Leg(
                    id: n,
                    mode: part.line.transportType,
                    label: part.line.label,
                    direction: part.line.destination ?? "",
                    fromName: part.from.name,
                    toName: part.to.name,
                    platform: part.from.platform,
                    plannedDeparture: dep,
                    plannedArrival: max(arr, dep),
                    departureDelay: part.from.departureDelay ?? 0,
                    arrivalDelay: part.to.arrivalDelay ?? 0,
                    realTime: part.realTime ?? false,
                    cancelled: part.isCancelled ?? false,
                    meters: Int(part.distance ?? 0)
                ))
            }
            guard let first = legs.first, let last = legs.last else { continue }

            let rides = legs.filter { !$0.isWalk }
            let leave: Date
            let arrive: Date
            let finalWalk: Int
            if let firstRide = rides.first, let lastRide = rides.last {
                // Walks before the first ride and after the last one keep their planned length.
                leave = firstRide.departure.addingTimeInterval(first.plannedDeparture.timeIntervalSince(firstRide.plannedDeparture))
                let tail = last.plannedArrival.timeIntervalSince(lastRide.plannedArrival)
                arrive = lastRide.arrival.addingTimeInterval(tail)
                finalWalk = Int((tail / 60).rounded())
            } else {
                leave = first.plannedDeparture
                arrive = last.plannedArrival
                finalWalk = Int((arrive.timeIntervalSince(leave) / 60).rounded())
            }
            trips.append(Trip(
                id: "\(destination.id)#\(index)",
                destination: destination,
                legs: legs,
                leave: leave,
                arrive: arrive,
                finalWalkMinutes: max(0, finalWalk),
                cancelled: rides.contains { $0.cancelled }
            ))
        }
        return trips.sorted { $0.leave < $1.leave }
    }

    /// Not gone yet and not cancelled.
    static func isUpcoming(_ trip: Trip, now: Date) -> Bool {
        !trip.cancelled && trip.leave >= now.addingTimeInterval(-60)
    }

    /// The stop has real service: the trip leaves soon and ends at the stop by ride, not after a long walk.
    static func isSoon(_ trip: Trip, now: Date) -> Bool {
        isUpcoming(trip, now: now)
            && trip.leave <= now.addingTimeInterval(Double(AppConfig.maxWaitMinutes) * 60)
            && trip.finalWalkMinutes <= AppConfig.maxFinalWalkMinutes
    }

    /// Fastest = earliest arrival; on a tie the later departure (less waiting), then fewer changes.
    static func fastest(_ trips: [Trip]) -> Trip? {
        trips.min { a, b in
            if a.arrive != b.arrive { return a.arrive < b.arrive }
            if a.leave != b.leave { return a.leave > b.leave }
            return a.changes < b.changes
        }
    }

    static func bestSoon(_ stop: StopResult, now: Date) -> Trip? {
        fastest(stop.trips.filter { isSoon($0, now: now) })
    }

    /// The fastest trip to the base stop (the first in the list). The next stops are fallbacks for the night:
    /// a stop is taken over the ones before it only when those have no service soon, or would get you to the final
    /// address more than OTTFallbackMinutes later than the best stop (e.g. a route that waits for the first morning bus).
    static func plan(_ stops: [StopResult], now: Date) -> Plan {
        var candidates: [Candidate] = []
        for (index, stop) in stops.enumerated() {
            if let trip = bestSoon(stop, now: now) {
                candidates.append(Candidate(index: index, stop: stop, trip: trip))
            }
        }
        if let bestEta = candidates.map({ $0.trip.eta }).min() {
            let limit = bestEta.addingTimeInterval(Double(AppConfig.fallbackMinutes) * 60)
            if let pick = candidates.first(where: { $0.trip.eta <= limit }) {
                return Plan(stops: stops, chosen: pick.trip, chosenStop: pick.stop,
                            usedFallback: pick.index > 0, nothingSoon: false, made: now)
            }
        }
        // No stop has service soon (e.g. late at night): show what reaches the final address first.
        let upcoming = stops.flatMap { $0.trips }.filter { isUpcoming($0, now: now) }
        let best = upcoming.min { a, b in a.eta < b.eta }
        let stop = best.flatMap { trip in stops.first { $0.id == trip.destination.id } }
        return Plan(stops: stops, chosen: best, chosenStop: stop,
                    usedFallback: stop != nil && stop?.id != stops.first?.id,
                    nothingSoon: true, made: now)
    }
}

private struct Candidate {
    let index: Int
    let stop: StopResult
    let trip: Trip
}

extension Plan {
    /// Other trips to the chosen stop, by leave time.
    var moreOptions: [Trip] {
        guard let chosen, let stop = chosenStop else { return [] }
        let pool = stop.trips.filter { trip in
            trip.id != chosen.id && (nothingSoon ? Planner.isUpcoming(trip, now: made) : Planner.isSoon(trip, now: made))
        }
        return Array(pool.prefix(3))
    }

    var otherStops: [StopResult] {
        stops.filter { $0.id != chosenStop?.id }
    }

    var note: String? {
        guard let base = stops.first?.destination.name else { return nil }
        if nothingSoon { return "No service soon to any stop" }
        if usedFallback { return "No good connection to \(base) now" }
        return nil
    }
}
