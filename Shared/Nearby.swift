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

/// The first page: the stations around you and the boards of the closest few.
struct NearbyState: Sendable {
    static let boardCount = 3

    let stations: [Station]         // by distance
    let boards: [Board]             // the closest `boardCount` stations, by distance
    let error: String?
}

enum NearbyLoader {
    static func load(latitude: Double, longitude: Double, client: MVGClient) async -> NearbyState {
        do {
            let raw = try await client.nearbyStations(latitude: latitude, longitude: longitude)
            var seen = Set<String>()
            let stations = raw
                .filter { !$0.globalId.isEmpty }
                .map { Station(id: $0.globalId, name: $0.name, meters: Int($0.distance.rounded()), modes: $0.transportTypes) }
                .sorted { $0.meters < $1.meters }
                .filter { seen.insert($0.id).inserted }
            let closest = Array(stations.prefix(NearbyState.boardCount))
            guard !closest.isEmpty else {
                return NearbyState(stations: [], boards: [], error: "No station found near you.")
            }
            var byId: [String: Board] = [:]
            await withTaskGroup(of: Board.self) { group in
                for station in closest {
                    group.addTask { await Self.board(for: station, client: client) }
                }
                for await board in group {
                    byId[board.id] = board
                }
            }
            return NearbyState(stations: stations, boards: closest.compactMap { byId[$0.id] }, error: nil)
        } catch {
            return NearbyState(stations: [], boards: [], error: error.localizedDescription)
        }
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
