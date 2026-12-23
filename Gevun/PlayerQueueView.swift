import GevunCore
import SwiftUI
import UIKit

/// The songs up next, shown in the player. Drag a song's handle to move it, swipe to remove it, or
/// touch and hold it for more.
struct PlayerQueueView: View {
    /// Shuffle, repeat and crossfade above the songs. Off beside controls that already have them.
    let showsModes: Bool
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(SharePresenter.self) private var presenter
    private var player: PlayerStore { store.player }
    @State private var isScrolled = false

    var body: some View {
        let queue = interface.queue
        VStack(alignment: .leading, spacing: 0) {
            if showsModes {
                PlaybackModes().padding(.horizontal, NowPlayingView.panelMargin).padding(.bottom, 16)
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Continue Playing").font(.headline)
                    Text(source(of: queue)).font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                if !queue.upcoming.isEmpty {
                    Button("Clear") { player.clearUpNext() }.font(.subheadline.weight(.semibold))
                        .buttonStyle(.plain).foregroundStyle(.white.opacity(0.7))
                        .frame(minHeight: 44).contentShape(Rectangle())
                        .accessibilityLabel("Clear Up Next")
                }
            }.frame(minHeight: 44).padding(.horizontal, NowPlayingView.panelMargin)
            QueueList(
                songs: Array(queue.upcoming), firstIndex: queue.index + 1, store: store, presenter: presenter,
                theme: theme, isScrolled: $isScrolled
            ).topFade(isScrolled)
        }.padding(.top, NowPlayingView.panelFade)
    }

    private func source(of queue: PlaybackQueue) -> String {
        if queue.upcoming.isEmpty { return "Nothing up next" }
        if let song = queue.current, let albumID = song.albumId, let album = song.album, !album.isEmpty,
            queue.upcoming.allSatisfy({ $0.albumId == albumID })
        {
            return "From \(album)"
        }
        return queue.upcoming.count.counted("song")
    }
}

/// A UIKit list, which can show drag handles and swipe actions at the same time.
private struct QueueList: UIViewRepresentable {
    let songs: [Song]
    /// The first song's position in the whole queue.
    let firstIndex: Int
    let store: AppStore
    let presenter: SharePresenter
    let theme: AppTheme
    @Binding var isScrolled: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let coordinator = context.coordinator
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.backgroundColor = .clear
        configuration.showsSeparators = false
        configuration.trailingSwipeActionsConfigurationProvider = { [weak coordinator] path in
            let remove = UIContextualAction(style: .destructive, title: "Remove") { _, _, done in
                coordinator?.remove(at: path.item)
                done(true)
            }
            remove.image = UIImage(systemName: "trash")
            return UISwipeActionsConfiguration(actions: [remove])
        }
        let view = UICollectionView(
            frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
        view.backgroundColor = .clear
        view.showsVerticalScrollIndicator = false
        view.alwaysBounceVertical = true
        view.contentInsetAdjustmentBehavior = .never
        // Clear of the fade above the controls.
        view.contentInset.bottom = 40
        view.delegate = coordinator
        coordinator.connect(view)
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.update(self, animated: view.window != nil)
    }

    /// A row. A song can be queued more than once, so its ID alone doesn't tell rows apart.
    struct Row: Hashable {
        let songID: String
        let occurrence: Int
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDelegate {
        private var parent: QueueList
        private var isScrolled = false
        private var songs: [Row: Song] = [:]
        private var source: UICollectionViewDiffableDataSource<Int, Row>?

        init(_ parent: QueueList) { self.parent = parent }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            let scrolled = scrollView.contentOffset.y > 4
            guard scrolled != isScrolled else { return }
            isScrolled = scrolled
            // This can happen while SwiftUI is updating, when its state can't change.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                parent.isScrolled = isScrolled
            }
        }

        func connect(_ view: UICollectionView) {
            let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, row in
                self?.configure(cell, for: row)
            }
            let source = UICollectionViewDiffableDataSource<Int, Row>(collectionView: view) { view, path, row in
                view.dequeueConfiguredReusableCell(using: cell, for: path, item: row)
            }
            source.reorderingHandlers.canReorderItem = { _ in true }
            source.reorderingHandlers.didReorder = { [weak self] transaction in
                guard let self else { return }
                var from: Int?
                var to: Int?
                for change in transaction.difference {
                    switch change {
                    case .remove(let offset, _, _): from = offset
                    case .insert(let offset, _, _): to = offset
                    }
                }
                guard let from, let to else { return }
                let first = self.parent.firstIndex
                self.parent.store.player.moveInUpNext(from: first + from, to: first + to)
            }
            self.source = source
        }

        func update(_ parent: QueueList, animated: Bool) {
            self.parent = parent
            guard let source else { return }
            var seen: [String: Int] = [:]
            var updated: [Row: Song] = [:]
            let rows = parent.songs.map { song in
                let row = Row(songID: song.id, occurrence: seen[song.id, default: 0])
                seen[song.id, default: 0] += 1
                updated[row] = song
                return row
            }
            let current = source.snapshot()
            // Only rows already on screen need drawing again when a song's details change.
            let changed = current.itemIdentifiers.filter {
                updated[$0] != nil && updated[$0] != songs[$0]
            }
            songs = updated
            guard current.itemIdentifiers != rows || !changed.isEmpty else { return }
            var snapshot = NSDiffableDataSourceSnapshot<Int, Row>()
            snapshot.appendSections([0])
            snapshot.appendItems(rows)
            snapshot.reconfigureItems(changed)
            source.apply(
                snapshot,
                animatingDifferences: animated && !current.itemIdentifiers.isEmpty
                    && !UIAccessibility.isReduceMotionEnabled)
        }

        func remove(at item: Int) { parent.store.player.removeFromUpNext(at: parent.firstIndex + item) }

        private func remove(_ row: Row) {
            guard let item = source?.indexPath(for: row)?.item else { return }
            remove(at: item)
        }

        private func configure(_ cell: UICollectionViewListCell, for row: Row) {
            guard let song = songs[row] else { return }
            cell.contentConfiguration = UIHostingConfiguration {
                QueueRow(song: song) { [weak self] in self?.remove(row) }
                    .environment(parent.store).environment(parent.store.player.interface)
                    .environment(parent.presenter).environment(\.appTheme, parent.theme)
                    .environment(\.colorScheme, .dark)
            }
            .margins(.horizontal, NowPlayingView.panelMargin).margins(.vertical, 5)
            cell.accessories = [
                .reorder(
                    displayed: .always,
                    options: .init(tintColor: .white.withAlphaComponent(0.45), showsVerticalSeparator: false))
            ]
            cell.configurationUpdateHandler = { cell, state in
                var background = UIBackgroundConfiguration.clear()
                background.cornerRadius = 10
                if state.cellDragState != .none {
                    background.backgroundColor = UIColor(white: 0.25, alpha: 0.9)
                } else if state.isHighlighted {
                    background.backgroundColor = .white.withAlphaComponent(0.1)
                }
                cell.backgroundConfiguration = background
            }
        }

        func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
            view.deselectItem(at: path, animated: true)
            parent.store.player.select(parent.firstIndex + path.item)
        }
    }
}

private struct QueueRow: View {
    let song: Song
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(id: song.coverArt, size: 192, cornerRadius: 6).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.body).foregroundStyle(.white)
                Text(song.artistName).font(.subheadline).foregroundStyle(.white.opacity(0.6))
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .contextMenu { SongActions(song: song, remove: remove, removeTitle: "Remove from Queue") }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Shuffle, repeat and crossfade, as a row of capsules that fill in while they're on.
private struct PlaybackModes: View {
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    @AppStorage(PreferenceKey.crossfadeEnabled) private var crossfade = false

    var body: some View {
        let mode = interface.queue.repeatMode
        HStack(spacing: 12) {
            capsule("Shuffle", on: interface.queue.shuffled) {
                store.player.toggleShuffle()
            } icon: {
                Image(systemName: "shuffle")
            }
            capsule("Repeat", on: mode != .off, value: mode.rawValue) {
                store.player.cycleRepeat()
            } icon: {
                RepeatIcon(mode: mode)
            }
            capsule("Crossfade", on: crossfade) {
                crossfade.toggle()
                store.player.refreshCrossfade()
            } icon: {
                CrossfadeIcon()
            }
        }
    }

    private func capsule(
        _ label: String, on: Bool, value: String? = nil, action: @escaping () -> Void,
        @ViewBuilder icon: () -> some View
    ) -> some View {
        Button(action: action) {
            icon().font(.system(size: 17, weight: .semibold))
                .cutOut(on, from: Capsule(), idle: 0.12)
                .frame(maxWidth: .infinity).frame(height: 38)
        }
        .buttonStyle(PlayerButtonStyle())
        .accessibilityLabel(label).accessibilityValue(value ?? (on ? "On" : "Off"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The repeat symbol, drawn again stroke by stroke each time the mode changes.
private struct RepeatIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let mode: RepeatMode

    var body: some View {
        ZStack {
            Image(systemName: mode == .one ? "repeat.1" : "repeat").id(mode)
                // The old symbol leaves at once, so the two never fade through each other.
                .transition(
                    reduceMotion
                        ? .identity : .asymmetric(insertion: .init(.symbolEffect(.drawOn)), removal: .identity))
        }.animation(.default, value: mode)
    }
}

/// One song's volume falling as the next one's rises.
private struct CrossfadeIcon: View {
    var body: some View {
        ZStack {
            curve(rising: false)
            curve(rising: true).opacity(0.55)
        }.frame(width: 21, height: 15)
    }

    private func curve(rising: Bool) -> some View {
        Path { path in
            let start: CGFloat = rising ? 14 : 1
            let end: CGFloat = rising ? 1 : 14
            path.move(to: CGPoint(x: 1, y: start))
            path.addCurve(
                to: CGPoint(x: 20, y: end), control1: CGPoint(x: 11, y: start), control2: CGPoint(x: 10, y: end))
        }.stroke(style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
    }
}
