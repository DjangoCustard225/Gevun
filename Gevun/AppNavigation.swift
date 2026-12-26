import GevunCore
import Observation
import SwiftUI

/// A page in a tab's navigation stack.
enum LibraryPage: Hashable {
    case section(LibrarySection)
    /// An album to open, and whether to show only its downloaded songs.
    case album(Album, downloadedOnly: Bool = false)
    case artist(Artist)
    case playlist(Playlist)
    case genre(String)
    /// All of a shelf on an artist's page.
    case songs([Song], title: String)
    case albums([Album], title: String)
    case artists([Artist], title: String)
}

enum AppTab: Hashable {
    case library, settings, search
    /// Only in the sidebar; in the compact layout these are pages of the Library tab.
    case section(LibrarySection), playlist(String)
}

/// Which tab and pages are open. Kept outside the views, so folding an iPhone or resizing a window
/// moves between the tab bar and the sidebar without losing the page.
@MainActor @Observable
final class AppNavigation {
    var tab = AppTab.library {
        didSet { if tab != oldValue { lastChange = (oldValue, .now) } }
    }
    @ObservationIgnored private var lastChange: (from: AppTab, at: ContinuousClock.Instant)?
    var paths: [AppTab: [LibraryPage]] = [:]
    /// Changes when pages move between tabs. A stack that's off screen shows a blank page if its
    /// pages are swapped, so it's rebuilt instead.
    private(set) var revisions: [AppTab: Int] = [:]
    var searching = false
    /// Whether the search field should take the cursor once it's on screen. Opening the tab alone doesn't ask.
    var searchRequested = false
    /// Whether there's room for the sidebar.
    private(set) var hasSidebar = false
    /// Whether the tabs that are only in the sidebar exist.
    private(set) var showsSections = false
    /// Whether tabs are in the bar at the top of the screen, with the sidebar closed.
    var topBarShown = false

    /// Whether the page in view is an artist's.
    var showsArtist: Bool { if case .artist? = paths[tab]?.last { true } else { false } }

    func path(_ tab: AppTab) -> Binding<[LibraryPage]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }

    func search() {
        tab = .search
        searchRequested = true
    }

    /// Closes every page, for example after switching servers.
    func reset() {
        for tab in paths.keys { revisions[tab, default: 0] += 1 }
        paths = [:]
        searching = false
        tab = .library
    }

    func setSidebar(_ visible: Bool, playlists: [Playlist]) {
        guard visible != hasSidebar else { return }
        if visible {
            if case .section(let section)? = paths[.library]?.first {
                var target = AppTab.section(section)
                var rest = Array((paths[.library] ?? []).dropFirst())
                if section == .playlists, case .playlist(let playlist)? = rest.first {
                    target = .playlist(playlist.id)
                    rest.removeFirst()
                }
                paths[target] = rest
                revisions[target, default: 0] += 1
                revisions[.library, default: 0] += 1
                paths[.library] = []
                if tab == .library { tab = target }
            }
        } else {
            // The system may already have left a tab the smaller layout doesn't have.
            var current = tab
            if let lastChange, lastChange.at.duration(to: .now) < .milliseconds(500) {
                switch lastChange.from {
                case .section, .playlist: current = lastChange.from
                default: break
                }
            }
            var start: [LibraryPage]?
            switch current {
            case .section(let section): start = [.section(section)]
            case .playlist(let id):
                start = [.section(.playlists)] + playlists.filter { $0.id == id }.map(LibraryPage.playlist)
            default: break
            }
            if let start {
                paths[.library] = start + (paths[current] ?? [])
                revisions[.library, default: 0] += 1
                revisions[current, default: 0] += 1
                paths[current] = []
                tab = .library
            }
        }
        hasSidebar = visible
        if visible {
            topBarShown = false
            showsSections = true
        } else {
            // Hiding a tab while it's still selected makes the system select another one, so let
            // the move to Library finish first, and undo any selection the system still makes.
            let target = tab
            Task {
                for step in 0..<5 {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !hasSidebar else { return }
                    showsSections = false
                    if step < 4, tab != target { tab = target }
                }
            }
        }
    }
}

extension EnvironmentValues {
    /// Whether pages have the width, or too little height, for a cover beside its heading.
    @Entry var wideLayout = false
    /// Whether pages are laid out as on iPad, rather than on an iPhone on its side.
    var roomyLayout: Bool { wideLayout && verticalSizeClass != .compact }
    /// The space at both sides of an artwork page, which its shelves scroll across.
    @Entry var pageMargin: CGFloat = 20
}

extension View {
    /// Keeps `AppNavigation.topBarShown` up to date; only a tab's own content can tell.
    func reportsTabBarPlacement(for tab: AppTab) -> some View { modifier(TabBarPlacementReporter(tab: tab)) }
}

private struct TabBarPlacementReporter: ViewModifier {
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.tabBarPlacement) private var placement
    let tab: AppTab

    func body(content: Content) -> some View {
        // Tabs off screen keep an old placement.
        let topBar = navigation.tab == tab ? placement.map { $0 == .topBar } : nil
        content.onChange(of: topBar, initial: true) { _, topBar in
            if let topBar { navigation.topBarShown = topBar }
        }
    }
}
