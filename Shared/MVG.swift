import Foundation

// MVG's trip planner (the one www.mvg.de uses): GET https://www.mvg.de/api/bgw-pt/v3/routes
// One request per stop per tap, no polling: MVG tolerates moderate private, non-commercial use (mvg.de imprint).
// Decoded leniently: a field MVG leaves out stays nil instead of failing the whole answer.

struct MVGStop: Decodable, Sendable {
    let name: String
    let platform: String?
    let planned: Date?          // MVG calls it plannedDeparture on both ends of a part
    let departureDelay: Int?
    let arrivalDelay: Int?

    private enum Keys: String, CodingKey {
        case name, platform, plannedDeparture, departureDelayInMinutes, arrivalDelayInMinutes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        if let n = try? c.decode(Int.self, forKey: .platform) {
            platform = String(n)
        } else {
            platform = try? c.decode(String.self, forKey: .platform)
        }
        planned = (try? c.decode(String.self, forKey: .plannedDeparture)).flatMap { MVGDate.parse($0) }
        departureDelay = try? c.decode(Int.self, forKey: .departureDelayInMinutes)
        arrivalDelay = try? c.decode(Int.self, forKey: .arrivalDelayInMinutes)
    }
}

struct MVGLine: Decodable, Sendable {
    let label: String           // "U6", "50", "Fussweg"
    let transportType: String   // UBAHN, SBAHN, TRAM, BUS, REGIONAL_BUS, BAHN, PEDESTRIAN, ...
    let destination: String?

    private enum Keys: String, CodingKey { case label, transportType, destination }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        label = (try? c.decode(String.self, forKey: .label)) ?? ""
        transportType = (try? c.decode(String.self, forKey: .transportType)) ?? ""
        destination = try? c.decode(String.self, forKey: .destination)
    }
}

struct MVGPart: Decodable, Sendable {
    let from: MVGStop
    let to: MVGStop
    let line: MVGLine
    let distance: Double?
    let realTime: Bool?
    let isCancelled: Bool?
}

struct MVGRoute: Decodable, Sendable {
    let parts: [MVGPart]
}

enum MVGDate {
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// "2026-12-20T22:02:00+01:00"
    static func parse(_ text: String) -> Date? {
        plain.date(from: text) ?? fractional.date(from: text)
    }

    /// "2026-12-20T21:01:25.000Z", the form MVG's own site sends
    static func query(_ date: Date) -> String {
        fractional.string(from: date)
    }
}

enum TransitError: LocalizedError {
    case http(Int)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .http(let code): return "MVG answered with error \(code)."
        case .unreadable: return "MVG sent an answer this app can't read."
        }
    }
}

/// GET https://www.mvg.de/api/bgw-pt/v3/stations/nearby?latitude=&longitude=
struct MVGNearbyStation: Decodable, Sendable {
    let globalId: String
    let name: String
    let distance: Double
    let transportTypes: [String]

    private enum Keys: String, CodingKey { case globalId, name, distanceInMeters, transportTypes }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        globalId = (try? c.decode(String.self, forKey: .globalId)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        distance = (try? c.decode(Double.self, forKey: .distanceInMeters)) ?? 0
        transportTypes = (try? c.decode([String].self, forKey: .transportTypes)) ?? []
    }
}

/// GET https://www.mvg.de/api/bgw-pt/v3/departures?globalId= (times are milliseconds since 1970)
struct MVGDeparture: Decodable, Sendable {
    let planned: Date?
    let live: Date?
    let delay: Int?
    let realtime: Bool
    let cancelled: Bool
    let label: String
    let transportType: String
    let destination: String
    let platform: String?
    let lineId: String

    private enum Keys: String, CodingKey {
        case plannedDepartureTime, realtimeDepartureTime, delayInMinutes, realtime, cancelled
        case label, transportType, destination, platform, lineId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        planned = (try? c.decode(Double.self, forKey: .plannedDepartureTime)).map { Date(timeIntervalSince1970: $0 / 1000) }
        live = (try? c.decode(Double.self, forKey: .realtimeDepartureTime)).map { Date(timeIntervalSince1970: $0 / 1000) }
        delay = try? c.decode(Int.self, forKey: .delayInMinutes)
        realtime = (try? c.decode(Bool.self, forKey: .realtime)) ?? false
        cancelled = (try? c.decode(Bool.self, forKey: .cancelled)) ?? false
        label = (try? c.decode(String.self, forKey: .label)) ?? ""
        transportType = (try? c.decode(String.self, forKey: .transportType)) ?? ""
        destination = (try? c.decode(String.self, forKey: .destination)) ?? ""
        if let n = try? c.decode(Int.self, forKey: .platform) {
            platform = String(n)
        } else {
            platform = try? c.decode(String.self, forKey: .platform)
        }
        lineId = (try? c.decode(String.self, forKey: .lineId)) ?? ""
    }
}

struct MVGClient: Sendable {
    private static let base = "https://www.mvg.de/api/bgw-pt/v3/"
    private static let modes = "SCHIFF,RUFTAXI,BAHN,UBAHN,TRAM,SBAHN,BUS,REGIONAL_BUS"

    let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config)
    }

    func routes(latitude: Double, longitude: Double, to stationId: String, at date: Date) async throws -> [MVGRoute] {
        try await get("routes", [
            URLQueryItem(name: "originLatitude", value: String(format: "%.6f", latitude)),
            URLQueryItem(name: "originLongitude", value: String(format: "%.6f", longitude)),
            URLQueryItem(name: "destinationStationGlobalId", value: stationId),
            URLQueryItem(name: "routingDateTime", value: MVGDate.query(date)),
            URLQueryItem(name: "routingDateTimeIsArrival", value: "false"),
            URLQueryItem(name: "transportTypes", value: Self.modes),
        ])
    }

    func nearbyStations(latitude: Double, longitude: Double) async throws -> [MVGNearbyStation] {
        try await get("stations/nearby", [
            URLQueryItem(name: "latitude", value: String(format: "%.6f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.6f", longitude)),
        ])
    }

    func departures(stationId: String) async throws -> [MVGDeparture] {
        try await get("departures", [
            URLQueryItem(name: "globalId", value: stationId),
            URLQueryItem(name: "limit", value: "60"),
            URLQueryItem(name: "transportTypes", value: Self.modes),
        ])
    }

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> T {
        var url = URLComponents(string: Self.base + path)!
        url.queryItems = query
        var request = URLRequest(url: url.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw TransitError.http(http.statusCode)
        }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else {
            throw TransitError.unreadable
        }
        return value
    }
}
