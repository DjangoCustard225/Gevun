import SwiftUI
import GevunCore

enum LibraryCategory: String, CaseIterable, Identifiable, Hashable {
    case albums, artists, songs
    var id: Self { self }
    var title: String { rawValue.capitalized }
}

/// The parts of the Library page, each of which can be hidden in Settings.
enum LibrarySection: String, CaseIterable, Identifiable {
    case albums, artists, songs, genres, playlists, favorites, downloaded, recentlyAdded
    var id: Self { self }
    var title: String {
        switch self {
        case .recentlyAdded: "Recently Added"
        default: rawValue.capitalized
        }
    }
    var symbol: String {
        switch self {
        case .albums: "square.stack"
        case .artists: "person.2"
        case .songs: "music.note"
        case .genres: "guitars"
        case .playlists: "music.note.list"
        case .favorites: "star"
        case .downloaded: "arrow.down.circle"
        case .recentlyAdded: "clock"
        }
    }

    /// Hidden sections, stored as a comma-separated list so new sections start visible.
    static func hidden(in stored: String) -> Set<Self> {
        Set(stored.split(separator: ",").compactMap { Self(rawValue: String($0)) })
    }
    static func storage(for hidden: Set<Self>) -> String {
        allCases.filter(hidden.contains).map(\.rawValue).joined(separator: ",")
    }

    /// The links at the top of the Library page, in the user's order. Sections added in a later
    /// version join at the end of their default place. Recently Added is a shelf and always comes last.
    static func links(in stored: String) -> [Self] {
        let saved = stored.split(separator: ",").compactMap { Self(rawValue: String($0)) }
        let links = allCases.filter { $0 != .recentlyAdded }
        return saved.filter(links.contains) + links.filter { !saved.contains($0) }
    }
}

extension LibrarySection {
    /// The page each section opens from the Library page.
    @MainActor @ViewBuilder func destination(_ store: AppStore) -> some View {
        switch self {
        case .albums: LibraryView(category: .albums)
        case .artists: LibraryView(category: .artists)
        case .songs: LibraryView(category: .songs)
        case .genres: GenresView(known: store.pages.genres)
        case .playlists: PlaylistsView()
        case .favorites: FavoritesView(known: store.pages.favorites)
        case .downloaded: DownloadedView()
        case .recentlyAdded: EmptyView()
        }
    }
}

/// The Library tab: links into the library, then the newest albums.
struct LibraryHomeView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(AppNavigation.self) private var navigation
    @AppStorage(PreferenceKey.hiddenLibrarySections) private var hiddenSections = ""
    @AppStorage(PreferenceKey.librarySectionOrder) private var sectionOrder = ""

    var body: some View {
        let sidebar = navigation.hasSidebar
        let hidden = LibrarySection.hidden(in: hiddenSections)
        // The sidebar lists these itself, which leaves this page to the newest albums.
        let links = sidebar ? [] : LibrarySection.links(in: sectionOrder).filter { !hidden.contains($0) }
        let showsRecent = sidebar || !hidden.contains(.recentlyAdded)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(links) { section in
                    link(section)
                    RowDivider(inset: section == links.last ? 0 : 48)
                }
                if showsRecent {
                    if !sidebar {
                        Text("Recently Added").font(.title2.weight(.bold)).foregroundStyle(.primary)
                            .accessibilityAddTraits(.isHeader)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, links.isEmpty ? 0 : 28).padding(.bottom, 14)
                    }
                    AlbumGrid(albums: store.recentAlbums)
                }
                if links.isEmpty && !showsRecent {
                    ContentUnavailableView(
                        "Library is hidden", systemImage: "eye.slash",
                        description: Text("Choose what to show in Settings > Library."))
                }
            }
            .scrollPageContent()
        }
        .steadyBottom()
        .navigationTitle(sidebar ? "Recently Added" : "Library")
        .pageBackground()
        .task(id: "\(store.sessionID):\(store.downloads.connected):\(showsRecent)") {
            if showsRecent { await store.loadRecentAlbums() }
        }
        .refreshable { if showsRecent { await store.loadRecentAlbums(force: true) } }
        .sharePresentation()
    }

    private func link(_ section: LibrarySection) -> some View {
        NavigationLink(value: LibraryPage.section(section)) {
            HStack(spacing: 16) {
                Image(systemName: section.symbol).font(.title3).foregroundStyle(theme.secondary).frame(width: 32)
                Text(section.title).font(.title3).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.secondary)
            }
            .padding(.vertical, 14).contentShape(Rectangle())
        }
        .buttonStyle(.card)
        .accessibilityIdentifier("library.\(section.rawValue)")
    }
}

/// Settings > Library: which sections the Library page shows, and in what order.
struct LibrarySectionsView: View {
    @Environment(\.appTheme) private var theme
    @AppStorage(PreferenceKey.hiddenLibrarySections) private var hiddenSections = ""
    @AppStorage(PreferenceKey.librarySectionOrder) private var sectionOrder = ""

    var body: some View {
        List {
            Section {
                ForEach(LibrarySection.links(in: sectionOrder)) { section in
                    Toggle(isOn: binding(section)) { Label(section.title, systemImage: section.symbol) }
                }
                .onMove { source, destination in
                    var links = LibrarySection.links(in: sectionOrder)
                    links.move(fromOffsets: source, toOffset: destination)
                    sectionOrder = links.map(\.rawValue).joined(separator: ",")
                }
            } footer: {
                Text("Drag to reorder. Hiding a section only removes it from the Library page. Nothing is deleted.")
            }
            .listRowBackground(theme.surface)
            Section {
                Toggle(isOn: binding(.recentlyAdded)) {
                    Label(LibrarySection.recentlyAdded.title, systemImage: LibrarySection.recentlyAdded.symbol)
                }
            }
            .listRowBackground(theme.surface)
        }
        .tint(theme.switchTint)
        // Always shows the reorder handles; the switches keep working alongside them.
        .environment(\.editMode, .constant(.active))
        .toolbar {
            if !sectionOrder.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Reset Order") { sectionOrder = "" }
                }
            }
        }
        .steadyBottom()
        .navigationTitle("Library").navigationBarTitleDisplayMode(.inline)
        .pageBackground()
    }

    private func binding(_ section: LibrarySection) -> Binding<Bool> {
        Binding {
            !LibrarySection.hidden(in: hiddenSections).contains(section)
        } set: { shown in
            var hidden = LibrarySection.hidden(in: hiddenSections)
            if shown { hidden.remove(section) } else { hidden.insert(section) }
            hiddenSections = LibrarySection.storage(for: hidden)
        }
    }
}

/// The full list of albums, artists or songs, opened from the Library tab.
struct LibraryView: View {
    @Environment(AppStore.self) private var store
    let category: LibraryCategory
    private var loading: Bool { store.libraryLoading.contains(category) }
    private var message: String? { store.libraryErrors[category] }
    var body: some View {
        @Bindable var store = store
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let message {
                    ErrorState(message: message) { Task { await store.loadLibrary(category) } }
                }
                content
                if loading {
                    ProgressView().accessibilityLabel("Loading \(category.title.lowercased())").frame(
                        maxWidth: .infinity
                    ).padding(16)
                }
            }.scrollPageContent()
        }
        .steadyBottom()
        .navigationTitle(category.title)
        .toolbar {
            if category == .albums {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort albums", selection: $store.albumOrder) {
                            ForEach(AlbumOrder.allCases) { order in Text(order.title).tag(order) }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }.accessibilityLabel("Sort albums")
                }
            }
        }
        .pageBackground()
        // Also runs when the connection comes back, so a list that failed offline loads by itself.
        .task(
            id:
                "\(category.rawValue):\(category == .albums ? store.albumOrder.rawValue : ""):\(store.sessionID):\(store.downloads.connected)"
        ) {
            await store.ensureLibrary(category)
        }
        .refreshable { await store.loadLibrary(category) }
        .sharePresentation()
    }

    @ViewBuilder private var content: some View {
        switch category {
        case .albums:
            if store.albums.isEmpty {
                empty(
                    "No albums yet", symbol: "square.stack",
                    message: "Albums in your server's music library will appear here.")
            } else {
                AlbumGrid(albums: store.albums)
                if store.moreAlbums && message == nil {
                    ScrollPaginationTrigger(enabled: !loading) { await store.loadLibrary(.albums, more: true) }
                        .id("\(store.sessionID):\(store.albumOrder.rawValue):\(store.albums.count)")
                }
            }
        case .artists:
            if store.artists.isEmpty {
                empty("No artists yet", symbol: "person.2", message: "Your library's artists will appear here.")
            } else {
                ArtistList(artists: store.artists)
            }
        case .songs:
            if store.songs.isEmpty {
                empty(
                    "No songs yet", symbol: "music.note",
                    message: "Songs in your server's music library will appear here.")
            } else {
                SongList(songs: store.songs)
                if store.moreSongs && message == nil {
                    ScrollPaginationTrigger(enabled: !loading) { await store.loadLibrary(.songs, more: true) }
                        .id("\(store.sessionID):\(store.songs.count)")
                }
            }
        }
    }

    @ViewBuilder private func empty(_ title: String, symbol: String, message: String) -> some View {
        if !loading && self.message == nil {
            ContentUnavailableView(title, systemImage: symbol, description: Text(message)).padding(.vertical, 24)
        }
    }
}
