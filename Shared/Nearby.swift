import Foundation

/// A station near you (MVG's nearby list).
struct Station: Identifiable, Hashable, Sendable {
    let id: String          // MVG globalId
    let name: String
    let meters: Int
    let modes: [String]
}

/// One departure on a station's board. `time` is MVG's live time when it has one.
struct Departure: Identifiable, Sendable {
    let id: String
    let mode: String
    let label: String
    let destination: String
    let planned: Date
    let time: Date
    let delay: Int
    let live: Bool
    let cancelled: Bool
    let platform: String?

    var route: String { "\(mode)|\(label)|\(destination)" }
}

/// All upcoming departures of one line in one direction.
struct DepartureGroup: Identifiable, Sendable {
    let id: String
    let departures: [Departure]     // by time, never empty
    var first: Departure { departures[0] }
}

struct Board: Identifiable, Sendable {
    let station: Station
    let departures: [Departure]     // by time
    let error: String?

    var id: String { station.id }

    func upcoming(now: Date) -> [Departure] {
        departures.filter { $0.time >= now.addingTimeInterval(-30) }
    }

    /// The ids of the next departure of every kind of transport at the station (U-Bahn, tram, bus, ...).
    /// These are always shown, so a busy bus stop can't push the U-Bahn or tram off the screen.
    func firstOfEachMode(_ list: [Departure]) -> Set<String> {
        var modes = Set<String>()
        var ids = Set<String>()
        for departure in list where modes.insert(departure.mode).inserted {
            ids.insert(departure.id)
        }
        return ids
    }

    /// About `count` next departures for a card, in time order, always including the next one of every kind
    /// of transport at the station.
    func preview(now: Date, count: Int) -> [Departure] {
        let list = upcoming(now: now)
        let must = firstOfEachMode(list)
        var chosen = list.filter { must.contains($0.id) }
        for departure in list where chosen.count < count && !must.contains(departure.id) {
            chosen.append(departure)
        }
        return chosen.sorted { $0.time < $1.time }
    }

    /// One group per line and direction, ordered by each group's next departure.
    func groups(now: Date) -> [DepartureGroup] {
        var order: [String] = []
        var byRoute: [String: [Departure]] = [:]
        for departure in upcoming(now: now) {
            if byRoute[departure.route] == nil { order.append(departure.route) }
            byRoute[departure.route, default: []].append(departure)
        }
        return order.map { DepartureGroup(id: $0, departures: byRoute[$0] ?? []) }
    }
}

/// The first page: the stations around you and the boards of the ones it shows.
struct NearbyState: Sendable {
    let stations: [Station]         // by distance
    let boards: [Board]             // in page order: the big one first, then the cards
    let error: String?
}

enum NearbyLoader {
    static let closestCount = 3

    static func load(latitude: Double, longitude: Double, pinnedId: String?, client: MVGClient) async -> NearbyState {
        do {
            let raw = try await client.nearbyStations(latitude: latitude, longitude: longitude)
            var seen = Set<String>()
            let stations = raw
                .filter { !$0.globalId.isEmpty }
                .map { Station(id: $0.globalId, name: $0.name, meters: Int($0.distance.rounded()), modes: $0.transportTypes) }
                .sorted { $0.meters < $1.meters }
                .filter { seen.insert($0.id).inserted }
            let shown = pick(stations, pinnedId: pinnedId)
            guard !shown.isEmpty else {
                return NearbyState(stations: [], boards: [], error: "No station found near you.")
            }
            var byId: [String: Board] = [:]
            await withTaskGroup(of: Board.self) { group in
                for station in shown {
                    group.addTask { await Self.board(for: station, client: client) }
                }
                for await board in group {
                    byId[board.id] = board
                }
            }
            return NearbyState(stations: stations, boards: shown.compactMap { byId[$0.id] }, error: nil)
        } catch {
            return NearbyState(stations: [], boards: [], error: error.localizedDescription)
        }
    }

    /// Which stations the page shows, in order: the pinned stop (your base stop) whenever MVG lists it near
    /// you (MVG's nearby list reaches about 1 km), else the closest station; then the closest others,
    /// `closestCount` stations in all.
    static func pick(_ stations: [Station], pinnedId: String?) -> [Station] {
        var shown: [Station] = []
        if let pinnedId, let pinned = stations.first(where: { $0.id == pinnedId }) {
            shown.append(pinned)
        }
        for station in stations where shown.count < closestCount {
            if !shown.contains(where: { $0.id == station.id }) {
                shown.append(station)
            }
        }
        return shown
    }

    static func board(for station: Station, client: MVGClient) async -> Board {
        do {
            let raw = try await client.departures(stationId: station.id)
            var departures: [Departure] = []
            for (index, item) in raw.enumerated() {
                guard let planned = item.planned else { continue }
                departures.append(Departure(
                    id: "\(index)-\(item.lineId)",
                    mode: item.transportType,
                    label: item.label,
                    destination: item.destination,
                    planned: planned,
                    time: item.live ?? planned,
                    delay: item.delay ?? 0,
                    live: item.realtime,
                    cancelled: item.cancelled,
                    platform: item.platform
                ))
            }
            departures.sort { $0.time < $1.time }
            return Board(station: station, departures: departures, error: nil)
        } catch {
            return Board(station: station, departures: [], error: error.localizedDescription)
        }
    }
}
