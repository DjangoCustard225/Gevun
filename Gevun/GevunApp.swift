import SwiftUI
import GevunCore

@main
struct GevunApp: App {
    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var delegate
    @State private var store = AppStore()
    @State private var navigation = AppNavigation()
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
                .environment(navigation)
                .environmentObject(store.player)
                .environment(store.player.interface)
                .environment(store.appearance)
                .onAppear { appearance.apply() }
                .onChange(of: appearance) { _, mode in mode.apply() }
                // No scroll bars anywhere; sheets and pushed pages inherit this.
                .scrollIndicators(.hidden)
        }
        .commands { PlaybackCommands(player: store.player, navigation: navigation) }
    }
}

/// The iPad menu bar's Controls menu, and shortcuts for a hardware keyboard.
private struct PlaybackCommands: Commands {
    let player: PlayerStore
    let navigation: AppNavigation

    var body: some Commands {
        CommandMenu("Controls") {
            Button("Play or Pause", systemImage: "playpause") { player.toggle() }
                .keyboardShortcut(.space, modifiers: [])
            Button("Next Track", systemImage: "forward.end") { player.next() }.keyboardShortcut(.rightArrow)
            Button("Previous Track", systemImage: "backward.end") { player.previous() }.keyboardShortcut(.leftArrow)
            Divider()
            Button("Shuffle", systemImage: "shuffle") { player.toggleShuffle() }.keyboardShortcut("s")
            Button("Repeat", systemImage: "repeat") { player.cycleRepeat() }.keyboardShortcut("r")
            Divider()
            Button("Show or Hide Player", systemImage: "play.square") {
                player.expanded = !player.expanded && player.current != nil
            }.keyboardShortcut("p")
            Button("Search", systemImage: "magnifyingglass") {
                player.expanded = false
                navigation.search()
            }.keyboardShortcut("f")
        }
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(ArtworkAppearance.self) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @AppStorage(PreferenceKey.hiddenLibrarySections) private var hiddenSections = ""
    @AppStorage(PreferenceKey.librarySectionOrder) private var sectionOrder = ""
    @State private var searchQuery = ""
    @FocusState private var searchFocused: Bool

    /// iPad, and iPhone Duo's inner screen. Large iPhones on their side are wide but too short.
    private var hasSidebar: Bool { width == .regular && height == .regular }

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
            .environment(\.wideLayout, width == .regular || height == .compact)
            .onChange(of: hasSidebar, initial: true) { _, visible in
                navigation.setSidebar(visible, playlists: store.playlists)
            }
            .tint(appearance.theme.oled.accent)
            // Song menus inside the player present their own prompt.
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
                searchQuery = ""
                navigation.reset()
            }
            .task(id: "\(interface.expanded):\(store.sessionID):\(interface.current?.coverArt ?? "")") {
                guard !interface.expanded else { return }
                await appearance.update(
                    coverArt: interface.current?.coverArt, api: store.api, cache: store.artwork,
                    reduceMotion: reduceMotion)
            }
    }

    /// The sections Settings leaves visible, in the user's order. Playlists have their own part of the sidebar.
    private var sidebarSections: [LibrarySection] {
        let hidden = LibrarySection.hidden(in: hiddenSections)
        return LibrarySection.links(in: sectionOrder).filter { $0 != .playlists && !hidden.contains($0) }
    }

    @ViewBuilder private var appContent: some View {
        if store.instances.isEmpty {
            ConnectionView(firstConnection: true)
        } else {
            tabs
        }
    }

    private var tabs: some View {
        @Bindable var navigation = navigation
        return TabView(selection: $navigation.tab) {
            Tab("Search", systemImage: "magnifyingglass", value: .search, role: .search) {
                AlbumNavigationStack(tab: .search) {
                    MusicSearchView(query: $searchQuery)
                }
                .searchable(
                    text: $searchQuery, isPresented: $navigation.searching,
                    // iPad would shrink the field to a button.
                    placement: hasSidebar ? .navigationBarDrawer(displayMode: .always) : .automatic,
                    prompt: "Albums, artists, tracks"
                )
                .searchFocused($searchFocused)
                .task(id: navigation.searchRequests) {
                    guard navigation.searchRequests > 0 else { return }
                    // The field can only take the cursor once its tab is on screen.
                    guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                    navigation.searching = true
                    searchFocused = true
                }
            }
            // Beside the sidebar's own links, this tab only has the newest albums.
            Tab(
                navigation.hasSidebar ? "Recently Added" : "Library",
                systemImage: navigation.hasSidebar ? "clock" : "music.note.square.stack", value: AppTab.library
            ) {
                AlbumNavigationStack(tab: .library) { LibraryHomeView() }
            }
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                NavigationStack { SettingsView() }.tint(appearance.theme.oled.accent).floatingPlayer()
                    .reportsTabBarPlacement(for: .settings)
            }
            // Pinned to the bottom of the sidebar instead.
            .defaultVisibility(.hidden, for: .sidebar)
            TabSection("Library") {
                ForEach(sidebarSections) { section in
                    Tab(section.title, systemImage: section.symbol, value: AppTab.section(section)) {
                        AlbumNavigationStack(tab: .section(section)) { section.destination }
                    }
                }
            }
            .hidden(!navigation.showsSections)
            TabSection("Playlists") {
                Tab("All Playlists", systemImage: "square.grid.2x2", value: AppTab.section(.playlists)) {
                    AlbumNavigationStack(tab: .section(.playlists)) { PlaylistsView() }
                }
                ForEach(store.playlists) { playlist in
                    Tab(playlist.name, systemImage: "music.note.list", value: AppTab.playlist(playlist.id)) {
                        AlbumNavigationStack(tab: .playlist(playlist.id)) {
                            PlaylistDetailView(playlist: playlist)
                        }
                    }
                }
            }
            .sectionActions {
                Button("New Playlist", systemImage: "plus") { store.newPlaylistRequest = [] }
            }
            .hidden(!navigation.showsSections)
        }
        .tabViewStyle(.sidebarAdaptable)
        .defaultTabBarPlacement(.sidebar)
        .tabViewSidebarBottomBar {
            Button {
                navigation.tab = .settings
            } label: {
                Label("Settings", systemImage: "gearshape").foregroundStyle(.primary)
                    .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(.primary.opacity(navigation.tab == .settings ? 0.14 : 0), in: .capsule)
                    .contentShape(.capsule)
                    .padding(.horizontal, 20)
            }
            .buttonStyle(.plain).accessibilityAddTraits(navigation.tab == .settings ? .isSelected : [])
        }
        // The sidebar writes the selected row in white over the tint, so it can't be the white accent.
        .tint(hasSidebar && !navigation.topBarShown ? Color(white: 0.5) : appearance.theme.oled.accent)
        .tabViewSearchActivation(.searchTabSelection)
        .onChange(of: navigation.tab) { _, tab in
            if tab != .search { navigation.searching = false }
        }
        // Settings has no music pages, so pages chosen from there open in the library.
        .onChange(of: store.pageRequest) { _, page in
            if page != nil, navigation.tab == .settings { navigation.tab = .library }
        }
        .onChange(of: store.playlists) { _, playlists in
            if case .playlist(let id) = navigation.tab, !playlists.contains(where: { $0.id == id }) {
                navigation.tab = .section(.playlists)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: interface.currentID != nil && !navigation.hasSidebar) {
            MiniPlayer()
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
