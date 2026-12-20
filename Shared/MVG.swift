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

struct MVGClient: Sendable {
    private static let endpoint = "https://www.mvg.de/api/bgw-pt/v3/routes"
    private static let modes = "SCHIFF,RUFTAXI,BAHN,UBAHN,TRAM,SBAHN,BUS,REGIONAL_BUS"

    let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config)
    }

    func routes(latitude: Double, longitude: Double, to stationId: String, at date: Date) async throws -> [MVGRoute] {
        var url = URLComponents(string: Self.endpoint)!
        url.queryItems = [
            URLQueryItem(name: "originLatitude", value: String(format: "%.6f", latitude)),
            URLQueryItem(name: "originLongitude", value: String(format: "%.6f", longitude)),
            URLQueryItem(name: "destinationStationGlobalId", value: stationId),
            URLQueryItem(name: "routingDateTime", value: MVGDate.query(date)),
            URLQueryItem(name: "routingDateTimeIsArrival", value: "false"),
            URLQueryItem(name: "transportTypes", value: Self.modes),
        ]
        var request = URLRequest(url: url.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw TransitError.http(http.statusCode)
        }
        guard let routes = try? JSONDecoder().decode([MVGRoute].self, from: data) else {
            throw TransitError.unreadable
        }
        return routes
    }
}
