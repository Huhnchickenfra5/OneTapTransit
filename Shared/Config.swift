import Foundation

/// A stop the app plans trips to. The stops and their order come from the bundle's Info.plist
/// (key OTTDestinations), which tools/package.py writes when it signs the app, so the source code
/// holds no personal addresses and the stops can change without a rebuild.
struct Destination: Identifiable, Hashable, Sendable {
    let id: String          // MVG station globalId, e.g. "de:09162:2" (Marienplatz)
    let name: String
    let walkMinutes: Int    // walk from this stop to the final address
}

enum AppConfig {
    /// In order: the first is the base stop, the rest are fallbacks for when it has no service soon.
    static let destinations: [Destination] = {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "OTTDestinations") as? [[String: Any]] else { return [] }
        return raw.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty, let name = item["name"] as? String else { return nil }
            return Destination(id: id, name: name, walkMinutes: AppConfig.number(item["walk"]) ?? 0)
        }
    }()

    /// The final address, e.g. "Example Str. 1" (shown as "≈ 22:40 Example Str. 1").
    static let finalLabel: String = (Bundle.main.object(forInfoDictionaryKey: "OTTFinalLabel") as? String) ?? ""

    /// A stop counts as served when a trip leaves within this many minutes ...
    static let maxWaitMinutes: Int = AppConfig.number(Bundle.main.object(forInfoDictionaryKey: "OTTMaxWaitMinutes")) ?? 60

    /// ... and ends at the stop by ride, not with a longer walk than this.
    static let maxFinalWalkMinutes: Int = AppConfig.number(Bundle.main.object(forInfoDictionaryKey: "OTTMaxFinalWalkMinutes")) ?? 8

    /// A later stop in the list wins only if the ones before it would reach the final address more than
    /// this many minutes after the best stop.
    static let fallbackMinutes: Int = AppConfig.number(Bundle.main.object(forInfoDictionaryKey: "OTTFallbackMinutes")) ?? 10

    static func number(_ value: Any?) -> Int? {
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }
}
