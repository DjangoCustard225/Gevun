import GevunCore
import SwiftUI

/// The current song's lyrics. The player loads them as the song starts, so opening them doesn't wait.
@MainActor @Observable
final class LyricsModel {
    private(set) var versions: [StructuredLyrics] = []
    private(set) var loading = true
    private(set) var message: String?
    var selection = 0 { didSet { edition += 1 } }
    /// Goes up whenever `lyrics` changes, so views needn't compare every line.
    private(set) var edition = 0
    @ObservationIgnored private var revision = UUID()

    var lyrics: StructuredLyrics? { versions.indices.contains(selection) ? versions[selection] : nil }

    func load(from store: AppStore) async {
        let request = UUID()
        revision = request
        versions = []
        selection = 0
        message = nil
        loading = true
        guard let api = store.api, let song = store.player.current else {
            loading = false
            return
        }
        let session = store.sessionID
        func isCurrent() -> Bool {
            revision == request && store.sessionID == session && store.player.current?.id == song.id
                && !Task.isCancelled
        }
        if let saved = store.downloads.lyrics(songID: song.id, instance: api.instance) {
            versions = saved
            edition += 1
            loading = false
            return
        }
        if !store.downloads.connected {
            message = "Lyrics haven't been saved for this song. Connect to your server to load them."
            loading = false
            return
        }
        do {
            let values = try await api.lyrics(for: song)
            guard isCurrent() else { return }
            versions = values
            edition += 1
        } catch {
            guard isCurrent() else { return }
            message = error as? GevunError == .server(0) ? "This server doesn't support lyrics." : friendlyError(error)
        }
        loading = false
    }

    /// Names a version by its language, when the server knows it.
    func title(of index: Int) -> String {
        let code = versions[index].lang?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let language =
            ["", "und", "xxx"].contains(code.lowercased())
            ? "Lyrics" : Locale.current.localizedString(forLanguageCode: code) ?? code
        return "\(language) · \(versions[index].synced ? "Synced" : "Text") · \(index + 1)"
    }
}

struct LyricsView: View {
    let model: LyricsModel
    /// The lyrics keep their place in the song behind the artwork too, so opening them has nothing left to
    /// lay out or scroll. They only animate while they show.
    var isVisible = true
    @Environment(AppStore.self) private var store
    @State private var isScrolled = false

    var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .topTrailing) { versionMenu }
    }

    @ViewBuilder private var content: some View {
        if model.loading {
            ProgressView().tint(.white).padding(.top, 60).accessibilityLabel("Loading lyrics")
        } else if let message = model.message {
            VStack(alignment: .leading, spacing: 10) {
                Text("Couldn't load lyrics").font(.headline)
                Text(message).foregroundStyle(.white.opacity(0.6))
                Button("Try again", systemImage: "arrow.clockwise") { Task { await model.load(from: store) } }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NowPlayingView.panelMargin).padding(.top, NowPlayingView.panelFade)
        } else if let lyrics = model.lyrics {
            if lyrics.synced {
                SyncedLyrics(
                    lyrics: lyrics, edition: model.edition, isVisible: isVisible, player: store.player,
                    isScrolled: $isScrolled
                )
                .topFade(isScrolled)
            } else {
                plain(lyrics)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "quote.bubble").font(.largeTitle).foregroundStyle(.white.opacity(0.5))
                Text("No lyrics available").font(.headline)
            }.padding(.top, 60).accessibilityElement(children: .combine)
        }
    }

    private func plain(_ lyrics: StructuredLyrics) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(lyrics.line.indices, id: \.self) { index in
                    let text = lyrics.line[index].value
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        // An empty line is a pause between verses.
                        Color.clear.frame(height: 12).accessibilityHidden(true)
                    } else {
                        Text(text).font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.88))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NowPlayingView.panelMargin).padding(.top, 24).padding(.bottom, 80)
        }
        .scrollIndicators(.never).id(model.edition)
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentOffset.y > 4
        } action: {
            isScrolled = $1
        }
        .topFade(isScrolled)
    }

    @ViewBuilder private var versionMenu: some View {
        if model.versions.count > 1 {
            @Bindable var model = model
            Menu {
                Picker("Lyrics version", selection: $model.selection) {
                    ForEach(model.versions.indices, id: \.self) { index in
                        Text(model.title(of: index)).tag(index)
                    }
                }
            } label: {
                Image(systemName: "globe").font(.body.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 38, height: 38).glassEffect(.regular.interactive(), in: .circle)
            }.accessibilityLabel("Choose lyrics version")
        }
    }
}
