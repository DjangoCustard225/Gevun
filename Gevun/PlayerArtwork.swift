import GevunCore
import SwiftUI
import UIKit

/// The player's artwork, which moves to the corner to make room for the queue or the lyrics.
struct PlayerArtwork: View {
    /// The small artwork beside the queue or lyrics.
    struct Corner: Equatable {
        let side: CGFloat
        /// From the middle of the large artwork to the middle of the small one.
        let offset: CGSize
    }

    let id: String?
    @Binding var image: UIImage?
    /// Deepens the shadow, as it does in Apple Music while the music plays.
    var raised = false
    /// The cover's moving version.
    var motion: MotionArtworkStore.Clip?
    /// Where the moving version goes if it's larger than the cover, measured from the cover's corner.
    var stage: CGRect?
    var plays = false
    /// Where the artwork goes to make room for a panel.
    var corner = Corner(side: 0, offset: .zero)
    var isOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppStore.self) private var store

    /// The moving version's file, once it's on this device.
    @State private var video: Video?
    private struct Video: Equatable {
        let source: AlbumMotion.Clip
        let url: URL
    }

    private static let pixels = 1200

    private func cached(_ size: Int) -> UIImage? {
        guard let id, let api = store.api else { return nil }
        return store.artwork.cachedImage(id: id, api: api, size: size)
    }

    var body: some View {
        GeometryReader { geometry in
            // The mini player's cover stands in while the first one loads.
            if let image = cached(Self.pixels) ?? image ?? cached(MiniPlayer.artworkPixels) {
                ArtworkStage(
                    image: image, motion: motion, video: video?.source == motion?.source ? video?.url : nil,
                    stage: stage, plays: plays, raised: raised, corner: corner, progress: isOpen ? 1 : 0
                )
                .animation(reduceMotion ? nil : NowPlayingView.spring, value: isOpen)
            } else {
                ArtworkPlaceholder()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.playerArtworkCornerRadius, style: .continuous))
                    .scaleEffect(
                        isOpen ? corner.side / max(1, geometry.size.width) : 1
                    )
                    .offset(isOpen ? corner.offset : .zero)
                    .animation(reduceMotion ? nil : NowPlayingView.spring, value: isOpen)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        // Covers that couldn't load offline try again once the connection is back.
        .task(id: "\(store.sessionID):\(id ?? ""):\(store.downloads.connected)") { await load() }
        .task(id: motion?.source) {
            guard let motion, let url = await store.motionArtwork.video(of: motion) else { return }
            video = Video(source: motion.source, url: url)
        }
    }

    /// The last song's cover stays until this one's is ready, unless that takes a while.
    private func load() async {
        guard let id, let api = store.api else {
            image = nil
            return
        }
        if let cached = cached(Self.pixels) {
            image = cached
            return
        }
        // The size the lock screen uses is nearly as sharp, and is often there already.
        if let quick = cached(600) { image = quick }
        let waiting = Task {
            guard cached(600) == nil, (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            image = cached(MiniPlayer.artworkPixels)
        }
        defer { waiting.cancel() }
        let loaded = await store.artwork.image(id: id, api: api, size: Self.pixels)
        if !Task.isCancelled { image = loaded ?? cached(600) ?? cached(MiniPlayer.artworkPixels) }
    }

    /// Loads another song's cover ahead of time, so it's there as soon as the song starts.
    static func prepare(_ id: String?, in store: AppStore) async {
        guard let id, let api = store.api else { return }
        _ = await store.artwork.image(id: id, api: api, size: pixels)
    }
}

/// Animated by SwiftUI on its way to the corner, so it keeps step with the title. Its layout stays the same all
/// the way, which leaves little to do in each frame.
private struct ArtworkStage: View, @MainActor Animatable {
    let image: UIImage
    let motion: MotionArtworkStore.Clip?
    let video: URL?
    let stage: CGRect?
    let plays: Bool
    let raised: Bool
    let corner: PlayerArtwork.Corner
    /// From 0 for the large artwork to 1 for the small one.
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        ArtworkLayers(
            image: image, motion: motion, video: video, stage: stage, plays: plays, raised: raised, corner: corner,
            progress: progress)
    }
}

private struct ArtworkLayers: UIViewRepresentable {
    let image: UIImage
    let motion: MotionArtworkStore.Clip?
    let video: URL?
    let stage: CGRect?
    let plays: Bool
    let raised: Bool
    let corner: PlayerArtwork.Corner
    let progress: CGFloat

    func makeUIView(context: Context) -> PlayerArtworkView {
        let view = PlayerArtworkView()
        view.raise(raised, animated: false)
        return view
    }

    func updateUIView(_ view: PlayerArtworkView, context: Context) {
        view.show(image)
        if let motion, let stage, motion.still.size.width > 0 {
            view.play(nil, moving: false)
            view.fill(stage, with: motion)
            view.playTall(video, moving: plays)
        } else {
            view.fill(nil, with: nil)
            view.play(video, moving: plays)
        }
        view.move(to: corner, progress: progress)
        view.raise(raised, animated: true)
    }
}

/// The artwork itself, with its shadows.
final class PlayerArtworkView: UIView {
    /// Carries the artwork between the mini player and the full screen, inside another view.
    let carrier = UIView()
    /// Cuts the artwork to its shape, which is taller than wide for some moving covers.
    let frameView = UIView()
    let picture = UIImageView()
    private var motion: MotionVideoView?
    /// A moving cover that fills the top of the screen, below the picture, and its place there.
    private var tallCover: TallCoverView?
    private var stage: CGRect?
    let shadows = UIView()
    private let low = PlayerArtworkView.shadow(opacity: 0.18, radius: 10, drop: 5)
    private let high = PlayerArtworkView.shadow(opacity: 0.32, radius: 24, drop: 14)
    /// The low shadow as it looks around the small artwork, whose own size would make it faint.
    private let far = UIView()
    private let near = PlayerArtworkView.shadow(opacity: 0.18, radius: 10, drop: 5)
    private var raised = false
    private(set) var progress: CGFloat = 0
    private var corner = PlayerArtwork.Corner(side: 0, offset: .zero)

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        frameView.clipsToBounds = true
        frameView.layer.cornerRadius = Theme.playerArtworkCornerRadius
        frameView.layer.cornerCurve = .continuous
        addSubview(carrier)
        frameView.addSubview(picture)
        for view in [shadows, frameView] { carrier.addSubview(view) }
        for view in [far, near] { shadows.addSubview(view) }
        for view in [low, high] { far.addSubview(view) }
        near.alpha = 0
        high.alpha = 0
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func shadow(opacity: Float, radius: CGFloat, drop: CGFloat) -> UIView {
        let view = UIView()
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = opacity
        view.layer.shadowRadius = radius
        view.layer.shadowOffset = CGSize(width: 0, height: drop)
        return view
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard carrier.bounds.size != bounds.size || carrier.superview === self else { return }
        // Not `frame`, which is undefined while it's scaled.
        carrier.bounds = CGRect(origin: .zero, size: bounds.size)
        let outline = UIBezierPath(roundedRect: carrier.bounds, cornerRadius: Theme.playerArtworkCornerRadius)
        for view in [shadows, far, low, high, near] { view.frame = carrier.bounds }
        for view in [low, high] { view.layer.shadowPath = outline.cgPath }
        fitShadow()
        if let stage { layOutTallCover(on: stage) }
        place()
    }

    /// How much of its place across the top of the screen the artwork takes up.
    var tallness: CGFloat { stage == nil ? 0 : 1 - progress }
    /// Where the artwork belongs while nothing else moves it: its whole place, the corner or on the way.
    private var restingFrame: CGRect {
        let whole = stage ?? bounds
        func between(_ start: CGFloat, _ end: CGFloat) -> CGFloat { start + (end - start) * progress }
        let width = between(whole.width, corner.side), height = between(whole.height, corner.side)
        return CGRect(
            x: between(whole.midX, bounds.midX + corner.offset.width) - width / 2,
            y: between(whole.midY, bounds.midY + corner.offset.height) - height / 2, width: width, height: height)
    }
    var restingScale: CGFloat { max(0.01, restingFrame.width / max(1, bounds.width)) }
    var restingCenter: CGPoint { CGPoint(x: restingFrame.midX, y: restingFrame.midY) }
    /// The corners as they look on screen.
    var restingRadius: CGFloat { Theme.playerArtworkCornerRadius * (1 - tallness) }
    private var cornerScale: CGFloat { max(0.01, corner.side / max(1, bounds.width)) }

    /// The picture covers its moving version while that's small. In between, one fades into the other.
    static func pictureOpacity(tallness: CGFloat) -> CGFloat { 1 - min(1, tallness / 0.6) }

    /// Cuts the artwork to a square, or to its resting shape.
    func shape(square: Bool) {
        let width = bounds.width, height = square ? width : restingFrame.height / restingScale
        frameView.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        frameView.center = CGPoint(x: carrier.bounds.midX, y: carrier.bounds.midY)
        picture.frame = frameView.bounds
        motion?.frame = picture.bounds
        tallCover?.center = CGPoint(x: width / 2, y: height / 2)
    }

    func move(to corner: PlayerArtwork.Corner, progress: CGFloat) {
        guard corner != self.corner || progress != self.progress else { return }
        self.progress = progress
        if corner != self.corner {
            self.corner = corner
            fitShadow()
        }
        place()
    }

    /// Makes the small artwork's shadow as large as it needs to be to look right once it's scaled down.
    private func fitShadow() {
        let scale = cornerScale, radius = Theme.playerArtworkCornerRadius / scale
        near.layer.shadowRadius = 10 / scale
        near.layer.shadowOffset = CGSize(width: 0, height: 5 / scale)
        near.layer.shadowPath = UIBezierPath(roundedRect: carrier.bounds, cornerRadius: radius).cgPath
    }

    private func place() {
        far.alpha = stage == nil ? 1 - progress : 0
        near.alpha = progress
        guard carrier.superview === self else { return }
        carrier.center = restingCenter
        carrier.transform = CGAffineTransform(scaleX: restingScale, y: restingScale)
        shape(square: false)
        picture.alpha = Self.pictureOpacity(tallness: tallness)
        // The corners look the same at every size.
        frameView.layer.cornerRadius = restingRadius / restingScale
    }

    /// The artwork is about to move, inside another view.
    func takeOff() {
        motion?.waits = true
        tallCover?.video.waits = true
    }

    private var isAway: Bool { carrier.superview !== self }

    /// Takes the artwork back once it has arrived.
    func land() {
        shadows.alpha = 1
        let center = carrier.superview.map { convert(carrier.center, from: $0) }
        addSubview(carrier)
        motion?.waits = false
        tallCover?.video.waits = false
        if let center { carrier.center = center }
        // A moving cover may have turned up on the way.
        UIView.animate(springDuration: 0.4, bounce: 0) { self.place() }
        setNeedsLayout()
    }

    /// Plays the cover's moving version over it once that's ready.
    func play(_ url: URL?, moving: Bool) {
        guard let url else {
            motion?.removeFromSuperview()
            motion = nil
            return
        }
        let view = motion ?? MotionVideoView()
        if motion == nil {
            motion = view
            view.frame = picture.bounds
            view.alpha = 0
            view.onReady = { [weak view] in UIView.animate(withDuration: 0.3) { view?.alpha = 1 } }
            picture.addSubview(view)
        }
        view.waits = isAway
        view.show(url)
        view.plays = moving
    }

    /// Lets the artwork grow into a moving cover across the top of the screen, or back into the cover itself.
    func fill(_ stage: CGRect?, with clip: MotionArtworkStore.Clip?) {
        guard stage != self.stage || clip?.source != tallCover?.source else { return }
        let changesShape = (stage == nil) != (self.stage == nil)
        self.stage = stage
        if let clip, let stage, clip.source != tallCover?.source {
            let old = tallCover, new = TallCoverView(clip)
            tallCover = new
            frameView.insertSubview(new, belowSubview: picture)
            layOutTallCover(on: stage)
            if let old {
                new.alpha = 0
                UIView.animate(withDuration: 0.35) {
                    new.alpha = 1
                } completion: { _ in
                    old.removeFromSuperview()
                }
            }
        } else if let stage {
            layOutTallCover(on: stage)
        }
        guard changesShape, window != nil else { return place() }
        UIView.animate(springDuration: 0.45, bounce: 0) {
            self.place()
        } completion: { [weak self] _ in
            guard let self, self.stage == nil else { return }
            self.tallCover?.removeFromSuperview()
            self.tallCover = nil
        }
    }

    /// It keeps its size while the shape around it changes, since a video can't follow that smoothly.
    private func layOutTallCover(on stage: CGRect) {
        guard bounds.width > 0, stage.width > 0 else { return }
        UIView.performWithoutAnimation {
            tallCover?.bounds = CGRect(
                x: 0, y: 0, width: bounds.width, height: stage.height * bounds.width / stage.width)
            tallCover?.center = CGPoint(x: frameView.bounds.midX, y: frameView.bounds.midY)
            tallCover?.layoutIfNeeded()
        }
    }

    func playTall(_ url: URL?, moving: Bool) {
        guard let video = tallCover?.video else { return }
        video.waits = isAway
        video.show(url)
        video.plays = moving
    }

    func show(_ image: UIImage) {
        guard picture.image !== image else { return }
        if picture.image != nil, window != nil {
            let fade = CATransition()
            fade.duration = 0.25
            picture.layer.add(fade, forKey: "cover")
        }
        picture.image = image
    }

    func raise(_ raised: Bool, animated: Bool) {
        guard raised != self.raised else { return }
        self.raised = raised
        if animated {
            low.fade(to: raised ? 0 : 1, over: 0.35, .easeInEaseOut)
            high.fade(to: raised ? 1 : 0, over: 0.35, .easeInEaseOut)
        } else {
            low.alpha = raised ? 0 : 1
            high.alpha = raised ? 1 : 0
        }
    }
}
