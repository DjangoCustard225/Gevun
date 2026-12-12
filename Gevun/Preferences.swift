import Foundation
import GevunCore

/// Every `UserDefaults` key the app uses, so stored names live in one place and can't drift apart.
enum PreferenceKey {
    static let activeInstance = "activeInstance"
    static let appearance = "appearance"
    static let scrobbleEnabled = "scrobbleEnabled"
    static let streamQualityWiFi = "streamQualityWiFi"
    static let streamQualityCellular = "streamQualityCellular"
    static let hiddenLibrarySections = "hiddenLibrarySections"
    static let librarySectionOrder = "librarySectionOrder"
    static let favoritesOrder = "favoritesOrder"
    static let downloadsWiFiOnly = "downloadsWiFiOnly"
    /// Automatic queue sync is chosen per account.
    static func queueSync(_ namespace: String) -> String { "queueSync-" + namespace }
    /// Playlists kept downloaded and in sync, per account.
    static func offlinePlaylists(_ namespace: String) -> String { "offlinePlaylists-" + namespace }
    /// Settings from older versions that are no longer read.
    static let retired = ["streamBitRate"]
}

/// Streaming quality from Settings, chosen separately for Wi-Fi and mobile data.
enum PlaybackSettings {
    static let defaultQuality = DownloadQuality().storageValue

    static func streamingQuality(onWiFi: Bool) -> DownloadQuality {
        let key = onWiFi ? PreferenceKey.streamQualityWiFi : PreferenceKey.streamQualityCellular
        return DownloadQuality(storageValue: UserDefaults.standard.string(forKey: key) ?? defaultQuality)
    }
}
