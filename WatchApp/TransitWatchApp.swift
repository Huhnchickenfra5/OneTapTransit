import SwiftUI

@main
struct TransitWatchApp: App {
    @StateObject private var store = TripStore()

    var body: some Scene {
        WindowGroup {
            TripsScreen(store: store)
        }
    }
}
