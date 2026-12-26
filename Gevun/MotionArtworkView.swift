import AVFoundation
import GevunCore
import SwiftUI
import UIKit

/// Plays a moving cover's clip over and over, without sound.
final class MotionVideoView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    private var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private var looper: AVPlayerLooper?
    private var player: AVQueuePlayer?
    private var readiness: NSKeyValueObservation?
    private var notifications: [NSObjectProtocol] = []
    private var inBackground = false
    private var url: URL?
    /// The clip, read ahead of playing it.
    private var clip: AVURLAsset?
    /// Holds a new clip back while the artwork moves, since setting one up would make that stutter.
    var waits = false {
        didSet { if waits != oldValue { start() } }
    }
    /// Called once there's a picture to show.
    var onReady: () -> Void = {}

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        videoLayer.videoGravity = .resizeAspectFill
        for (name, background) in [
            (UIApplication.didEnterBackgroundNotification, true),
            (UIApplication.willEnterForegroundNotification, false),
        ] {
            notifications.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.inBackground = background
                        self?.update()
                    }
                })
        }
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    isolated deinit {
        notifications.forEach(NotificationCenter.default.removeObserver)
        looper?.disableLooping()
        player?.pause()
    }

    var plays = false {
        didSet { if plays != oldValue { update() } }
    }

    func show(_ url: URL?) {
        guard url != self.url else { return }
        self.url = url
        readiness = nil
        looper?.disableLooping()
        looper = nil
        player?.pause()
        player = nil
        videoLayer.player = nil
        clip = nil
        guard let url else { return }
        Task { [weak self] in
            let clip = await Self.read(url)
            guard let self, self.url == url else { return }
            self.clip = clip
            start()
        }
    }

    /// Otherwise the main thread would wait for the file.
    @concurrent private static func read(_ url: URL) async -> AVURLAsset {
        let clip = AVURLAsset(url: url)
        _ = try? await clip.load(.isPlayable, .duration, .tracks)
        return clip
    }

    private func start() {
        guard !waits, player == nil, let clip else { return }
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        // The music goes on in the background, not the clip.
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: clip))
        self.player = player
        videoLayer.player = player
        readiness = videoLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in if self?.clip === clip { self?.onReady() } }
        }
        update()
    }

    private func update() {
        if plays, !inBackground { player?.play() } else { player?.pause() }
    }
}

/// A moving cover across the top of the player, which it fades into below. Its first frame shows until the clip
/// plays.
final class TallCoverView: UIView {
    let source: AlbumMotion.Clip
    private let still = UIImageView()
    let video = MotionVideoView()
    private let shade = GradientView()
    private let fade = GradientView()

    init(_ clip: MotionArtworkStore.Clip) {
        source = clip.source
        super.init(frame: .zero)
        still.image = clip.still
        still.contentMode = .scaleAspectFill
        still.clipsToBounds = true
        // Keeps the time and battery readable.
        shade.show([(0, UIColor(white: 0, alpha: 0.3)), (1, .clear)])
        fade.show([
            (0.62, .black), (0.76, UIColor(white: 0, alpha: 0.75)), (0.9, UIColor(white: 0, alpha: 0.25)), (1, .clear),
        ])
        for view in [still, video, shade] { addSubview(view) }
        mask = fade
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        for view in [still, video, fade] { view.frame = bounds }
        shade.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(110, bounds.height))
    }
}

private final class GradientView: UIView {
    override static var layerClass: AnyClass { CAGradientLayer.self }

    func show(_ stops: [(CGFloat, UIColor)]) {
        guard let layer = layer as? CAGradientLayer else { return }
        layer.colors = stops.map(\.1.cgColor)
        layer.locations = stops.map { NSNumber(value: $0.0) }
    }
}

extension EnvironmentValues {
    /// The moving cover of the album whose page this is.
    @Entry var coverMotion: MotionArtworkStore.Clip? = nil
}

/// Plays a moving cover over the still one on an album's page, while it's in view.
struct MotionCoverView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let clip: MotionArtworkStore.Clip
    @State private var video: URL?
    @State private var visible = true

    var body: some View {
        Clip(url: video, plays: visible && !interface.expanded)
            .onScrollVisibilityChange(threshold: 0.1) { visible = $0 }
            .task(id: clip.source) {
                guard !reduceMotion, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
                // A page that's only passed through doesn't need it, and mobile data is left for the music.
                guard (try? await Task.sleep(for: .seconds(0.5))) != nil else { return }
                video = await store.motionArtwork.video(of: clip, ahead: true)
            }
    }

    private struct Clip: UIViewRepresentable {
        let url: URL?
        let plays: Bool

        func makeUIView(context: Context) -> MotionVideoView {
            let view = MotionVideoView()
            view.alpha = 0
            view.onReady = { [weak view] in UIView.animate(withDuration: 0.4) { view?.alpha = 1 } }
            return view
        }
        func updateUIView(_ view: MotionVideoView, context: Context) {
            view.show(url)
            view.plays = plays
        }
    }
}
