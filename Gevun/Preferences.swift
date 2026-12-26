import Foundation
import GevunCore

/// Every `UserDefaults` key the app uses, so stored names live in one place and can't drift apart.
enum PreferenceKey {
    static let activeInstance = "activeInstance"
    static let appearance = "appearance"
    static let scrobbleEnabled = "scrobbleEnabled"
    static let streamQualityWiFi = "streamQualityWiFi"
    static let streamQualityCellular = "streamQualityCellular"
    static let crossfadeEnabled = "crossfadeEnabled"
    static let crossfadeSeconds = "crossfadeSeconds"
    static let replayGain = "replayGain"
    /// Artists' photos and lettering, and albums' moving covers, from Apple Music.
    static let enrichArtistPage = "enrichArtistPage"
    static let hiddenLibrarySections = "hiddenLibrarySections"
    static let librarySectionOrder = "librarySectionOrder"
    static let favoritesOrder = "favoritesOrder"
    static let favoritesKind = "favoritesKind"
    static let downloadsWiFiOnly = "downloadsWiFiOnly"
    /// Automatic queue sync is chosen per account.
    static func queueSync(_ namespace: String) -> String { "queueSync-" + namespace }
    /// Playlists kept downloaded and in sync, per account.
    static func offlinePlaylists(_ namespace: String) -> String { "offlinePlaylists-" + namespace }
    /// Settings from older versions that are no longer read.
    static let retired = ["streamBitRate"] + formerEnrichment
    private static let formerEnrichment = ["artistPicturesEnabled", "motionArtworkEnabled"]

    /// Carries settings from older versions over, then forgets them. Photos and moving covers had a switch each;
    /// whoever turned both off keeps them off.
    static func migrate(_ defaults: UserDefaults = .standard) {
        if defaults.object(forKey: enrichArtistPage) == nil,
            formerEnrichment.allSatisfy({ defaults.object(forKey: $0) as? Bool == false })
        {
            defaults.set(false, forKey: enrichArtistPage)
        }
        retired.forEach(defaults.removeObject(forKey:))
    }

    /// Whether to look artists and albums up on Apple Music.
    static var enrichesArtistPage: Bool {
        UserDefaults.standard.object(forKey: enrichArtistPage) as? Bool != false
    }
}

/// Streaming quality from Settings, chosen separately for Wi-Fi and mobile data.
enum PlaybackSettings {
    static let defaultQuality = DownloadQuality().storageValue

    static func streamingQuality(onWiFi: Bool) -> DownloadQuality {
        let key = onWiFi ? PreferenceKey.streamQualityWiFi : PreferenceKey.streamQualityCellular
        return DownloadQuality(storageValue: UserDefaults.standard.string(forKey: key) ?? defaultQuality)
    }

    /// Whether plays are reported to the server, unless turned off.
    static var reportsListens: Bool {
        UserDefaults.standard.object(forKey: PreferenceKey.scrobbleEnabled) as? Bool != false
    }

    static let crossfadeRange: ClosedRange<Double> = 1...12
    static let defaultCrossfadeSeconds = 4.0
    /// How long songs overlap, or zero with crossfade off.
    static var crossfadeSeconds: Double {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: PreferenceKey.crossfadeEnabled) else { return 0 }
        let seconds = defaults.object(forKey: PreferenceKey.crossfadeSeconds) as? Double ?? defaultCrossfadeSeconds
        return min(max(seconds, crossfadeRange.lowerBound), crossfadeRange.upperBound)
    }
    static var replayGain: ReplayGainMode {
        UserDefaults.standard.string(forKey: PreferenceKey.replayGain).flatMap(ReplayGainMode.init) ?? .off
    }
}
