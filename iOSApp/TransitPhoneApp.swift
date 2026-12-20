import SwiftUI

// The iPhone app carries the watch app (that's how it gets onto the watch) and shows the same trips.
@main
struct TransitPhoneApp: App {
    @StateObject private var store = TripStore()

    var body: some Scene {
        WindowGroup {
            TripsScreen(store: store)
        }
    }
}
