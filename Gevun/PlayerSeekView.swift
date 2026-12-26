import Combine
import GevunCore
import SwiftUI

/// The progress bar, sized and shaded like Apple Music's, with the time played and the time left below it.
struct PlayerSeekView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(ArtworkAppearance.self) private var appearance
    @State private var scrub: Double = 0
    @State private var scrubbing = false
    @State private var scrubPlaybackID: UUID?

    var body: some View {
        let player = store.player, playbackID = interface.playbackID
        let isScrubbing = scrubbing && scrubPlaybackID == playbackID
        // Whole seconds on both sides, so the two times always add up to the length.
        let elapsed = isScrubbing ? scrub.rounded(.down) : Double(interface.seconds)
        let remaining = max(0, interface.duration.rounded(.down) - elapsed)
        SeekSlider(
            player: player, duration: interface.duration, seekable: interface.canSeek, tint: appearance.playerTint,
            onChange: { if player.playbackID == playbackID { scrub = $0 } },
            onCommit: { if player.playbackID == playbackID { player.seek($0) } }
        ) { editing in
            guard player.playbackID == playbackID else { return }
            if editing {
                scrub = player.elapsed
                scrubPlaybackID = playbackID
                scrubbing = true
            } else {
                scrubbing = false
                scrubPlaybackID = nil
            }
        }.id(playbackID).frame(height: 44)
            .overlay(alignment: .top) {
                HStack {
                    Text(TimeLabel.clock(elapsed))
                    Spacer()
                    Text("\u{2212}" + TimeLabel.clock(remaining))
                        .accessibilityLabel("\(TimeLabel.clock(remaining)) left")
                }
                .font(.caption2.weight(.semibold)).monospacedDigit().dynamicTypeSize(
                    ...DynamicTypeSize.xxxLarge
                )
                .foregroundStyle(Color(appearance.playerTint).opacity(isScrubbing ? 0.9 : 0.36))
                .animation(.easeOut(duration: 0.2), value: isScrubbing)
                .offset(y: 35.5).allowsHitTesting(false)
            }
            .onChange(of: playbackID) { _, _ in
                scrubbing = false
                scrub = 0
                scrubPlaybackID = nil
            }
    }
}

private struct SeekSlider: UIViewRepresentable {
    let player: PlayerStore
    let duration: Double
    /// Off until the song can seek, such as a restored one that hasn't loaded yet.
    let seekable: Bool
    let tint: UIColor
    var onChange: (Double) -> Void
    var onCommit: (Double) -> Void
    var onEditingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SeekControl {
        let control = SeekControl(player: player)
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        control.addTarget(context.coordinator, action: #selector(Coordinator.began), for: .editingDidBegin)
        control.addTarget(context.coordinator, action: #selector(Coordinator.ended(_:)), for: .editingDidEnd)
        return control
    }

    func updateUIView(_ control: SeekControl, context: Context) {
        context.coordinator.parent = self
        control.tint = tint
        control.duration = duration.isFinite ? max(0, duration) : 0
        control.draggable = seekable && control.duration > 0
        control.follow(player.elapsed)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: SeekSlider
        init(_ parent: SeekSlider) { self.parent = parent }
        @objc func changed(_ control: SeekControl) { parent.onChange(control.value) }
        @objc func began() { parent.onEditingChanged(true) }
        @objc func ended(_ control: SeekControl) {
            if !control.trackingCancelled { parent.onCommit(control.value) }
            parent.onEditingChanged(false)
            control.follow(parent.player.elapsed)
        }
    }

    /// Follows the song by itself, so SwiftUI has nothing to do between one second and the next.
    final class SeekControl: PlayerBar {
        var duration: Double = 0 { didSet { if duration != oldValue { update() } } }
        private(set) var value: Double = 0 { didSet { if value != oldValue { update() } } }
        private var clock: AnyCancellable?

        init(player: PlayerStore) {
            super.init(fill: 0.5, label: "Playback position")
            accessibilityIdentifier = "player.seek"
            clock = player.$elapsed.sink { [weak self] in self?.follow($0) }
        }

        /// Moves to the song's time, unless a finger holds the bar.
        func follow(_ elapsed: Double) {
            if !scrubbing { value = min(max(0, elapsed), duration) }
        }

        private func update() { fraction = duration > 0 ? value / duration : 0 }

        override var accessibilityValue: String? {
            get { "\(TimeLabel.clock(value)) of \(TimeLabel.clock(duration))" }
            set {}
        }

        override func drag(to x: CGFloat, from start: CGFloat) { move(to: x / max(1, bounds.width) * duration) }
        override func accessibilityIncrement() { adjust { move(to: value + 10) } }
        override func accessibilityDecrement() { adjust { move(to: value - 10) } }

        private func move(to seconds: Double) {
            value = min(duration, max(0, seconds))
            sendActions(for: .valueChanged)
        }
    }
}
