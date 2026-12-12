import SwiftUI
import GevunCore

@main
struct GevunApp: App {
    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var delegate
    @State private var store = AppStore()
    @AppStorage(PreferenceKey.appearance) private var appearance = AppearanceMode.dark
    /// The tab bar's glass turns dark over dark pages by itself, fading as they slide under it. A
    /// SwiftUI tint doesn't follow it, so the selected tab takes the label colour from UIKit, which does.
    init() {
        let bar = UITabBarAppearance()
        for layout in [
            bar.stackedLayoutAppearance, bar.inlineLayoutAppearance, bar.compactInlineLayoutAppearance,
        ] {
            layout.selected.iconColor = .label
            layout.selected.titleTextAttributes = [.foregroundColor: UIColor.label]
        }
        UITabBar.appearance().standardAppearance = bar
        UITabBar.appearance().scrollEdgeAppearance = bar
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environmentObject(store.player)
                .environment(store.player.interface)
                .environment(store.appearance)
                .onAppear { appearance.apply() }
                .onChange(of: appearance) { _, mode in mode.apply() }
                // No scroll bars anywhere; sheets and pushed pages inherit this.
                .scrollIndicators(.hidden)
        }
    }
}

private enum AppTab: Hashable {
    case library, settings, search
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(ArtworkAppearance.self) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection = AppTab.library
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
            .tint(appearance.theme.oled.accent)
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
                        AlbumNavigationStack(opensRequestedPages: selection == .library) { LibraryHomeView() }
                            .id(store.sessionID)
                    }
                    Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                        NavigationStack { SettingsView() }
                    }
                    Tab("Search", systemImage: "magnifyingglass", value: .search, role: .search) {
                        AlbumNavigationStack(opensRequestedPages: selection == .search) {
                            MusicSearchView(query: $searchQuery)
                        }
                        .searchable(
                            text: $searchQuery, isPresented: $searchPresented, prompt: "Albums, artists, tracks"
                        )
                        .id(store.sessionID)
                    }
                }
                .tabViewSearchActivation(.searchTabSelection)
                .onChange(of: selection) { _, tab in
                    if tab != .search { searchPresented = false }
                }
                // Settings has no music pages, so pages chosen from there open in the library.
                .onChange(of: store.pageRequest) { _, request in
                    if request != nil && selection == .settings { selection = .library }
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
