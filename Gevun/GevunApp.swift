import SwiftUI
import GevunCore

@main
struct GevunApp: App {
    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var delegate
    @State private var store = AppStore()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environmentObject(store.player)
                .environment(store.player.interface)
                .environment(store.appearance)
                .preferredColorScheme(.dark)
                // No scroll bars anywhere; sheets and pushed pages inherit this.
                .scrollIndicators(.hidden)
        }
    }
}

private enum AppTab: Hashable {
    case library, settings, search
    /// A Library section or playlist listed in the iPad sidebar.
    case section(LibrarySection)
    case playlist(String)
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(ArtworkAppearance.self) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PreferenceKey.hiddenLibrarySections) private var hiddenSections = ""
    @AppStorage(PreferenceKey.librarySectionOrder) private var sectionOrder = ""
    @State private var selection = AppTab.library
    /// iPad lists the Library sections and playlists in a sidebar, like Apple Music; iPhone keeps the
    /// Library page with its links.
    private let usesSidebar = UIDevice.current.userInterfaceIdiom == .pad
    private var sidebarSections: [LibrarySection] {
        LibrarySection.sidebar(hidden: hiddenSections, order: sectionOrder)
    }
    @State private var searchQuery = ""
    @State private var searchPresented = false

    var body: some View {
        @Bindable var store = store
        appContent
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { store.player.listening.checkpoint(urgent: true) }
            }
            .downloadPresentation()
            .background {
                PlayerPresentation(store: store, isPresented: interface.expanded, reduceMotion: reduceMotion)
            }
            .allowsHitTesting(!interface.expanded)
            .accessibilityHidden(interface.expanded)
            .background(AppBackground())
            .sheet(isPresented: $store.showConnection) {
                ConnectionView().environment(store).presentationDragIndicator(.visible)
            }
            .noticeAlert()
            .environment(\.appTheme, appearance.theme.oled)
            .tint(appearance.theme.accent)
            // Song menus inside the player's queue sheet present their own prompt.
            .newPlaylistPrompt(isActive: !interface.expanded)
            // Runs whenever the server becomes reachable: loads playlists for song menus if they
            // haven't loaded yet, and sends listens saved while offline.
            .task(id: "\(store.sessionID):\(store.downloads.connected)") {
                guard store.downloads.connected, let api = store.api else { return }
                await store.ensurePlaylists()
                await store.player.scrobbles.flush(api: api)
                // Kept playlists pick up songs added on other devices.
                await store.syncOfflinePlaylists()
            }
            .onChange(of: store.sessionID) { _, _ in
                store.downloadSelection = nil
                searchPresented = false; searchQuery = ""; selection = .library
            }
            .task(id: "\(interface.expanded):\(store.sessionID):\(interface.current?.coverArt ?? "")") {
                guard !interface.expanded else { return }
                await appearance.update(
                    coverArt: interface.current?.coverArt, api: store.api, cache: store.artwork,
                    reduceMotion: reduceMotion)
            }
    }

    private var appContent: some View {
        Group {
            if store.instances.isEmpty {
                ConnectionView(firstConnection: true)
            } else {
                TabView(selection: $selection) {
                    Tab("Library", systemImage: "music.note.square.stack", value: AppTab.library) {
                        AlbumNavigationStack { LibraryHomeView() }.id(store.sessionID)
                    }
                    // The sidebar lists the Library's sections itself.
                    .defaultVisibility(usesSidebar ? .hidden : .automatic, for: .sidebar)
                    if usesSidebar {
                        TabSection("Library") {
                            ForEach(sidebarSections) { section in
                                Tab(section.title, systemImage: section.symbol, value: AppTab.section(section)) {
                                    AlbumNavigationStack { section.destination }.id(store.sessionID)
                                }
                                .defaultVisibility(.hidden, for: .tabBar)
                            }
                        }
                        if !store.playlists.isEmpty {
                            TabSection("Playlists") {
                                ForEach(store.playlists) { playlist in
                                    Tab(
                                        playlist.name, systemImage: "music.note.list",
                                        value: AppTab.playlist(playlist.id)
                                    ) {
                                        AlbumNavigationStack { PlaylistDetailView(playlist: playlist) }
                                            .id(store.sessionID)
                                    }
                                    .defaultVisibility(.hidden, for: .tabBar)
                                }
                            }
                        }
                    }
                    Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                        NavigationStack { SettingsView() }
                    }
                    Tab("Search", systemImage: "magnifyingglass", value: .search, role: .search) {
                        AlbumNavigationStack { MusicSearchView(query: $searchQuery) }
                            .searchable(
                                text: $searchQuery, isPresented: $searchPresented, prompt: "Albums, artists, tracks"
                            )
                            .id(store.sessionID)
                    }
                }
                .tabViewStyle(.sidebarAdaptable)
                .tabViewSearchActivation(.searchTabSelection)
                // A section hidden in Settings, or a playlist deleted, while showing returns home.
                .onChange(of: sidebarSections) { _, sections in
                    if case .section(let section) = selection, !sections.contains(section) { selection = .library }
                }
                .onChange(of: store.playlists.map(\.id)) { _, ids in
                    if case .playlist(let id) = selection, !ids.contains(id) { selection = .library }
                }
                .onChange(of: selection) { _, tab in
                    if tab != .search { searchPresented = false }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory(isEnabled: interface.currentID != nil) {
                    MiniPlayer()
                }
            }
        }
    }
}

extension View {
    /// Shows `AppStore.notice`.
    fileprivate func noticeAlert() -> some View { modifier(NoticeAlert()) }
}

private struct NoticeAlert: ViewModifier {
    @Environment(AppStore.self) private var store
    func body(content: Content) -> some View {
        @Bindable var store = store
        content.alert("Gevun", isPresented: $store.notice.isPresent()) {
            Button("OK", role: .cancel) { store.notice = nil }
        } message: {
            Text(store.notice ?? "")
        }
    }
}
