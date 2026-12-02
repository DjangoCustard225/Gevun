import UIKit

/// Asks iOS for time to finish work if the app goes to the background, and hands it back exactly once.
@MainActor
final class BackgroundActivity {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // iOS calls this on the main thread when the time is up.
            MainActor.assumeIsolated { self?.end() }
        }
    }

    // Never leaves a background task running if the owner forgets to call `end()`.
    isolated deinit { end() }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
