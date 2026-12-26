import SwiftUI
import GevunCore

/// Loads more of a list before its end comes into view, so scrolling on doesn't have to stop and wait.
struct ScrollPaginationTrigger: View {
    /// How far ahead, which is about two screens of an iPhone.
    private static let reach: CGFloat = 1600
    let enabled: Bool
    let load: () async -> Void
    @State private var visible = false
    @State private var request: Task<Void, Never>?
    @State private var revision = UUID()

    var body: some View {
        // Reaches up behind the end of the list without taking up any room.
        Color.clear.frame(height: Self.reach)
            .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
            .padding(.top, 1 - Self.reach)
            .allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: enabled && visible, initial: true) { _, ready in
                guard ready, request == nil else { return }
                let token = UUID()
                revision = token
                request = Task {
                    await load()
                    if revision == token { request = nil }
                }
            }
            .onDisappear {
                revision = UUID()
                request?.cancel()
                request = nil
                visible = false
            }
    }
}

/// The controls under an album or playlist heading: a round shuffle button, a wide white Play button and a
/// round `trailing` button, all Liquid Glass.
struct PlaybackButtons<Trailing: View>: View {
    /// "album" or "playlist", for VoiceOver.
    let kind: String
    let songs: [Song]
    var alignment = HorizontalAlignment.center
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.roomyLayout) private var roomy
    /// The round button on the right, such as a `FavoriteCircle`.
    @ViewBuilder var trailing: Trailing

    var body: some View {
        let playable = !songs.isEmpty
        GlassEffectContainer {
            HStack(spacing: 14) {
                Group {
                    Button {
                        store.player.start(songs, shuffle: true)
                    } label: {
                        GlassCircle(symbol: "shuffle")
                    }
                    .accessibilityLabel("Shuffle \(kind)")
                    Button {
                        store.player.start(songs)
                    } label: {
                        // White on dark pages, black on light ones.
                        let light = colorScheme == .light
                        Label("Play", systemImage: "play.fill")
                            .font(.headline).foregroundStyle((light ? Color.white : .black).opacity(playable ? 1 : 0.6))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(width: 160, height: GlassCircle.side(roomy: roomy))
                            .contentShape(.capsule)
                            .glassEffect(
                                .regular.tint((light ? Color.black : .white).opacity(playable ? 1 : 0.35))
                                    .interactive(playable), in: .capsule)
                    }
                    .accessibilityLabel("Play \(kind)").accessibilityHint("Play songs in \(kind) order")
                    .accessibilityIdentifier("play-all")
                }
                // Nothing to play yet; the trailing button stays available.
                .disabled(!playable)
                trailing
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }
}

/// A round Liquid Glass button face with a symbol, used beside the Play button. Glass ignores
/// `opacity`, so a disabled button dims its symbol.
struct GlassCircle: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.roomyLayout) private var roomy
    let symbol: String
    /// Otherwise the size of the buttons beside Play.
    var side: CGFloat?
    var faint = false
    static func side(roomy: Bool) -> CGFloat { roomy ? 48 : 52 }
    var body: some View {
        let side = side ?? Self.side(roomy: roomy)
        Image(systemName: symbol).font(.title3.weight(.semibold))
            .foregroundStyle(.primary.opacity(!isEnabled ? 0.35 : faint ? 0.45 : 1))
            .frame(width: side, height: side)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(isEnabled), in: .circle)
    }
}

/// A row of choices like the one under the search field while searching, for pages without a search field.
/// The system draws its own picker in glass only there. Choices can be tapped or slid between.
struct GlassPicker<Value: Hashable>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String
    /// The choice under a finger that hasn't been lifted yet.
    @State private var touched: Value?

    var body: some View {
        let shown = touched ?? selection
        GeometryReader { geometry in
            let width = geometry.size.width / CGFloat(max(1, options.count))
            ZStack(alignment: .leading) {
                Capsule().fill(colorScheme == .dark ? Color.black.opacity(0.78) : Color.black.opacity(0.11))
                    .frame(width: width)
                    .offset(x: width * CGFloat(options.firstIndex(of: shown) ?? 0))
                HStack(spacing: 0) {
                    ForEach(options, id: \.self) { option in
                        Text(label(option)).font(.system(size: 14, weight: .medium)).lineLimit(1)
                            .minimumScaleFactor(0.7).frame(width: width).frame(maxHeight: .infinity)
                            .accessibilityAddTraits(option == selection ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { selection = option }
                    }
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.12), value: shown)
            .contentShape(.capsule)
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { touched = option(at: $0.location.x, width: width) }
                    .onEnded {
                        selection = option(at: $0.location.x, width: width)
                        touched = nil
                    })
        }
        .padding(4).frame(height: 36).frame(maxWidth: 710).glassEffect(.regular, in: .capsule)
        .sensoryFeedback(.selection, trigger: shown)
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }

    private func option(at x: CGFloat, width: CGFloat) -> Value {
        options[min(options.count - 1, max(0, Int(x / max(1, width))))]
    }
}

/// A tick for rows that can be selected, such as tabs and songs to add.
struct SelectionMark: View {
    @Environment(\.appTheme) private var theme
    let isSelected: Bool
    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3).foregroundStyle(isSelected ? theme.accent : theme.secondary)
    }
}

struct SectionTitle: View {
    let title: String
    var body: some View {
        Text(title).font(.title3.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A load failure in the same centred style as the empty states, with a way to retry.
struct ErrorState: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("Couldn’t load your music", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Try again", action: retry).buttonStyle(.glass)
        }
    }
}

/// Dims what's pressed, as the plain style does, and lights it up again quickly. The plain style takes its time, so
/// what a finger touches first stays dim while the page scrolls.
struct CardButtonStyle: ButtonStyle {
    /// Off for what has a long-press menu. iOS takes a picture of it as the finger lands, and still shows that
    /// one, dimmed, half a second after the page has started to scroll.
    var dims = true

    func makeBody(configuration: Configuration) -> some View {
        Pressable(label: configuration.label, pressed: dims && configuration.isPressed)
    }

    private struct Pressable<Label: View>: View {
        let label: Label
        let pressed: Bool
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            label.opacity(!isEnabled ? 0.5 : pressed ? 0.75 : 1)
                .animation(pressed ? nil : .easeOut(duration: 0.15), value: pressed)
        }
    }
}

extension ButtonStyle where Self == CardButtonStyle {
    static var card: Self { Self() }
}
