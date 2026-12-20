import CoreLocation

enum LocationError: LocalizedError {
    case denied
    case unavailable

    var errorDescription: String? {
        switch self {
        case .denied: return "Location is off for this app. Turn it on in Settings > Privacy & Security > Location Services."
        case .unavailable: return "Couldn't get your location. Try again."
        }
    }
}

/// One-shot location: a recent fix if there is one, otherwise one fresh reading (with a timeout).
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiters: [CheckedContinuation<CLLocation, Error>] = []
    private var authWaiters: [CheckedContinuation<Void, Never>] = []
    private var timeout: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func current() async throws -> CLLocation {
        if let last = manager.location, Self.isUsable(last, maxAge: 60) { return last }

        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                authWaiters.append(c)
                manager.requestWhenInUseAuthorization()
            }
        }
        switch manager.authorizationStatus {
        case .denied, .restricted: throw LocationError.denied
        default: break
        }

        do {
            return try await withCheckedThrowingContinuation { (c: CheckedContinuation<CLLocation, Error>) in
                waiters.append(c)
                guard waiters.count == 1 else { return }
                manager.requestLocation()
                timeout?.cancel()
                timeout = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 25_000_000_000)
                    if Task.isCancelled { return }
                    self?.finish(.failure(LocationError.unavailable))
                }
            }
        } catch {
            // A fix from the last 15 minutes beats no answer.
            if let last = manager.location, Self.isUsable(last, maxAge: 15 * 60) { return last }
            throw error
        }
    }

    private static func isUsable(_ location: CLLocation, maxAge: TimeInterval) -> Bool {
        location.horizontalAccuracy >= 0
            && location.horizontalAccuracy <= 1000
            && -location.timestamp.timeIntervalSinceNow <= maxAge
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        timeout?.cancel()
        timeout = nil
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume(with: result) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        MainActor.assumeIsolated { self.finish(.success(location)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { self.finish(.failure(error)) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard self.manager.authorizationStatus != .notDetermined else { return }
            let pending = self.authWaiters
            self.authWaiters = []
            for waiter in pending { waiter.resume() }
        }
    }
}
