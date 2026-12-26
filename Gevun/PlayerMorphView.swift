import GevunCore
import SwiftUI
import UIKit

/// Opens and closes the player the way Apple Music does: the mini player's glass grows into the full screen
/// while its cover flies to its place, and everything shrinks back when the player closes.
///
/// The card's size and the cover follow one spring. Its top edge follows another, which carries on at the
/// finger's speed after a pull but always heads for the mini player. Core Animation plays both, so they stay
/// smooth while the app is busy. Without a mini player to grow out of, the player slides over the page instead.
@MainActor
final class PlayerMorphView: UIView {
    private static let spring = PlayerSpring(response: 0.35, damping: 1)
    private static let openingTime = 0.5
    private static let closingTime = 0.55
    private static let fadingTime = 0.2

    private let anchor: MiniPlayerAnchor
    private let backdrop: UIView
    private let content: UIView
    /// The mini player's title and buttons, in the page's own colours.
    private let row: MiniPlayerRow
    /// The same in white, for a light page: it shows while the dark player is still behind it.
    private let whiteRow: MiniPlayerRow
    private let shade = UIView()
    /// Holds the card at its height on screen.
    private let mover = UIView()
    private let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let card = UIView()
    private var place: MiniPlayerAnchor.Place?
    private weak var artwork: PlayerArtworkView?
    /// Covers the mini player while it takes over from the player.
    private var cover: UIView?
    /// Counts openings and closings, so one that was interrupted doesn't finish later.
    private var run = 0

    /// How far the player has been pulled down.
    private(set) var pulled: CGFloat = 0

    init(anchor: MiniPlayerAnchor, backdrop: UIView, content: UIView, row: MiniPlayerRow, whiteRow: MiniPlayerRow) {
        self.anchor = anchor
        self.backdrop = backdrop
        self.content = content
        self.row = row
        self.whiteRow = whiteRow
        super.init(frame: .zero)
        shade.backgroundColor = .black
        shade.alpha = 0
        card.clipsToBounds = true
        card.layer.cornerCurve = .continuous
        for view in [shade, mover] { addSubview(view) }
        for view in [glass, card] { mover.addSubview(view) }
        for view in [backdrop, content, row, whiteRow] { card.addSubview(view) }
        cornerConfiguration = .corners(radius: .containerConcentric(minimum: 0))
        rest()
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        for view in [backdrop, content] where view.bounds.size != bounds.size {
            view.frame = CGRect(origin: .zero, size: bounds.size)
        }
        guard shade.bounds.size != bounds.size else { return }
        shade.frame = bounds
        mover.bounds = CGRect(origin: .zero, size: bounds.size)
        mover.center = CGPoint(x: bounds.midX, y: bounds.midY)
        for view in [glass, card] { view.frame = bounds }
    }

    // MARK: Opening and closing

    /// Lies in wait over the mini player. Glass takes its shape only once it has been drawn, so doing this before
    /// the player opens keeps its corners round from the first frame.
    func settle() {
        layoutIfNeeded()
        UIView.performWithoutAnimation {
            place = anchor.place(in: self)
            mover.transform = CGAffineTransform(translationX: 0, y: bottom)
            prepare()
            pose(open: false, wide: false)
        }
    }

    /// Fills the screen at once, for Reduce Motion.
    func fill() {
        run += 1
        UIView.performWithoutAnimation {
            mover.transform = .identity
            pose(open: true, wide: true)
            rest()
        }
    }

    func open() {
        let reopening = run > 0
        run += 1
        let run = run
        if !reopening { settle() }
        let start = reopening ? visibleProgress : 0
        if reopening { prepare() }
        if place != nil { anchor.hide() } else { anchor.show() }
        if let artwork, artwork.tallness == 0 { card.bringSubviewToFront(artwork.carrier) }
        if place != nil { handle?.fade(from: 0, to: 1, over: 0.2, .easeInEaseOut, delay: 0.12) }
        animate(Self.spring) {
            self.mover.transform = .identity
            if self.place != nil { self.pose(open: true, wide: true) }
        }
        pulled = 0
        play(for: Self.openingTime) { time in
            let progress = 1 - (1 - start) * Self.spring.remaining(at: time)
            return Moment(
                progress: progress, covered: progress, row: PlayerMorph.row(opening: progress),
                controls: PlayerMorph.controls(opening: progress), backdrop: PlayerMorph.backdrop(opening: progress))
        } completion: { [weak self] in
            if self?.run == run { self?.rest() }
        }
    }

    /// Closes from wherever the player is, carrying on at the finger's speed in points per second.
    func close(velocity: CGFloat, completion: @escaping () -> Void) {
        run += 1
        let run = run, start = visibleProgress, offset = settlePull()
        place = anchor.place(in: self)
        prepare()
        if place != nil { anchor.hide() } else { anchor.show() }
        // The title slides in over the cover.
        for view in [row, whiteRow] { card.bringSubviewToFront(view) }
        if place != nil {
            handle?.layer.removeAllAnimations()
            handle?.alpha = 0
        }
        let sideways = bounds.width > bounds.height
        let distance = bottom - offset, height = max(1, bottom)
        // After a flick the card settles with a slight bounce. However hard the flick, it stops at the mini player.
        let speed = distance > 1 ? min(4.5, max(0, velocity) / distance) : 0
        let fall = PlayerSpring(response: 0.35, damping: 1 - 0.2 * min(1, max(0, velocity) / 2000))
        UIView.performWithoutAnimation {
            // From the start the buttons are as far from the title as they'll end up.
            for view in [row, whiteRow] { view.place(in: place?.bar.width ?? 0) }
        }
        animate(Self.spring) { self.pose(open: false, wide: false) }
        animate(fall, velocity: speed) {
            self.mover.transform = CGAffineTransform(translationX: 0, y: self.bottom)
        }
        play(for: Self.closingTime) { time in
            let progress = start * Self.spring.remaining(at: time)
            return Moment(
                progress: progress, covered: distance / height * fall.remaining(at: time, velocity: -speed), row: 1,
                controls: PlayerMorph.controls(closing: progress, sideways: sideways),
                backdrop: PlayerMorph.backdrop(closing: progress))
        } completion: { [weak self] in
            self?.handOver(in: run, completion: completion)
        }
    }

    /// Swaps the player for the real mini player without a flash. They're in different windows, which don't always
    /// change in the same frame, and glass over glass looks brighter and blurrier. So a picture of the bar as it
    /// looks right now covers the swap and then fades away.
    private func handOver(in run: Int, completion: @escaping () -> Void) {
        guard self.run == run else { return }
        guard let place, let screen = window?.windowScene?.screen else { return completion() }
        // The glass has a thin outline just outside its edge.
        let area = place.bar.insetBy(dx: -2, dy: -2)
        let picture = screen.snapshotView(afterScreenUpdates: false), cover = UIView(frame: area)
        picture.frame.origin = CGPoint(x: -area.minX, y: -area.minY)
        cover.clipsToBounds = true
        cover.cornerConfiguration = .capsule()
        cover.addSubview(picture)
        addSubview(cover)
        self.cover = cover
        mover.isHidden = true
        anchor.show()
        Task {
            // The real bar takes a moment to be drawn again.
            try? await Task.sleep(for: .seconds(0.05))
            guard self.run == run else { return }
            cover.fade(to: 0, over: Self.fadingTime, .easeInEaseOut)
            try? await Task.sleep(for: .seconds(Self.fadingTime))
            if self.run == run { completion() }
        }
    }

    // MARK: Pulling

    func beginPull() {
        // An opening that's still going on doesn't finish under the finger.
        run += 1
        setCorners(radius: screenRadius)
        pull(to: settlePull())
    }

    func pull(to offset: CGFloat) {
        pulled = max(0, offset)
        mover.transform = CGAffineTransform(translationX: 0, y: pulled)
        shade.layer.removeAnimation(forKey: "opacity")
        shade.alpha = PlayerMorph.shade(covering: 1 - pulled / max(1, bottom))
    }

    func endPull(velocity: CGFloat) {
        run += 1
        let run = run, offset = pulled
        // Never so fast that the player would pass the top of the screen.
        let speed = offset > 1 ? min(3000, max(-17.9 * offset, velocity)) / offset : 0
        pulled = 0
        animate(Self.spring, velocity: -speed) { self.mover.transform = .identity }
        let height = max(1, bottom)
        CATransaction.play {
            shade.layer.follow("opacity", for: Self.openingTime) { time in
                PlayerMorph.shade(covering: 1 - offset / height * Self.spring.remaining(at: time, velocity: speed))
            }
        } completion: { [weak self] in
            if self?.run == run { self?.rest() }
        }
    }

    /// Stops the pull where it's seen on screen, which may be on its way back to the top.
    private func settlePull() -> CGFloat {
        let offset = max(0, (mover.layer.presentation() ?? mover.layer).affineTransform().ty)
        mover.layer.removeAllAnimations()
        mover.transform = CGAffineTransform(translationX: 0, y: offset)
        pulled = offset
        return offset
    }

    // MARK: Pieces

    private struct Moment {
        let progress, covered, row, controls, backdrop: Double
    }

    /// The card's share of the way from the mini player to the full screen, as seen on screen.
    private var visibleProgress: Double {
        guard let place else { return 1 }
        let height = (card.layer.presentation() ?? card.layer).bounds.height
        return min(1, max(0, (height - place.bar.height) / max(1, bounds.height - place.bar.height)))
    }

    /// Where the card's top edge ends up when it closes.
    private var bottom: CGFloat { place?.bar.minY ?? bounds.height }

    /// It shares its place with the mini player's title, so it arrives after that has faded and is gone as soon as
    /// the player closes.
    private var handle: UIView? { content.firstSubview(of: PlayerHandleView.self) }

    private var screenRadius: CGFloat { effectiveRadius(corner: .topLeft) }

    /// Puts the mini player's pieces on the card in place of the real ones.
    private func prepare() {
        cover?.removeFromSuperview()
        cover = nil
        mover.isHidden = false
        setCorners(radius: (card.layer.presentation() ?? card.layer).cornerRadius)
        if card.layer.cornerRadius == 0 { setCorners(radius: screenRadius) }
        glass.isHidden = place == nil
        row.isHidden = place == nil
        whiteRow.isHidden = place?.style != .light
        guard let place else { return }
        for view in [glass, row] { view.overrideUserInterfaceStyle = place.style }
        for view in [row, whiteRow] { view.fit(to: place.bar.size, layout: place.layout) }
        guard artwork == nil, let artwork = content.firstSubview(of: PlayerArtworkView.self),
            artwork.isVisible(in: content)
        else { return }
        self.artwork = artwork
        artwork.takeOff()
        artwork.carrier.center = artwork.convert(artwork.carrier.center, to: content)
        // One that fills the top of the screen lies behind the title.
        if artwork.tallness > 0 {
            card.insertSubview(artwork.carrier, belowSubview: content)
        } else {
            card.addSubview(artwork.carrier)
        }
    }

    /// Everything in its place at one end of the way or the other.
    private func pose(open: Bool, wide: Bool) {
        guard let place else { return }
        let frame = open ? bounds : CGRect(origin: CGPoint(x: place.bar.minX, y: 0), size: place.bar.size)
        for view in [glass, card] { view.frame = frame }
        setCorners(radius: open ? screenRadius : place.bar.height / 2)
        for view in [row, whiteRow] { view.place(in: wide ? frame.width : place.bar.width) }
        guard let artwork else { return }
        let carrier = artwork.carrier, side = max(1, artwork.bounds.width)
        if open {
            carrier.center = artwork.convert(artwork.restingCenter, to: content)
            carrier.transform = CGAffineTransform(scaleX: artwork.restingScale, y: artwork.restingScale)
            artwork.shape(square: false)
        } else {
            carrier.center = CGPoint(x: place.artwork.midX - place.bar.minX, y: place.artwork.midY - place.bar.minY)
            let scale = place.artwork.width / side
            carrier.transform = CGAffineTransform(scaleX: scale, y: scale)
            artwork.shape(square: true)
        }
    }

    private func setCorners(radius: CGFloat) {
        card.layer.cornerRadius = radius
        glass.cornerConfiguration = .corners(radius: .fixed(radius))
    }

    /// Fades that follow the springs. `moment` tells where everything is at a time.
    private func play(
        for duration: Double, _ moment: @escaping (Double) -> Moment, completion: @escaping @MainActor () -> Void
    ) {
        CATransaction.play {
            fade(for: duration, moment)
        } completion: {
            completion()
        }
    }

    private func fade(for duration: Double, _ moment: @escaping (Double) -> Moment) {
        shade.layer.follow("opacity", for: duration) { PlayerMorph.shade(covering: moment($0).covered) }
        guard let place else { return }
        content.layer.follow("opacity", for: duration) { moment($0).controls }
        backdrop.layer.follow("opacity", for: duration) { moment($0).backdrop }
        let light = place.style == .light
        row.layer.follow("opacity", for: duration) { moment($0).row * (light ? 1 - moment($0).backdrop : 1) }
        whiteRow.layer.follow("opacity", for: duration) { moment($0).row * moment($0).backdrop }
        guard let artwork else { return }
        let small = place.artwork.width / max(1, artwork.bounds.width), whole = artwork.restingScale
        artwork.shadows.layer.follow("opacity", for: duration) { moment($0).progress }
        // The corners as they should look, at the size the cover has on screen by then.
        let restingRadius = artwork.restingRadius, tallness = artwork.tallness
        artwork.frameView.layer.follow("cornerRadius", for: duration) { time in
            let progress = moment(time).progress
            let radius = MiniPlayer.artworkRadius + (restingRadius - MiniPlayer.artworkRadius) * progress
            return radius / (small + (whole - small) * progress)
        }
        artwork.picture.layer.follow("opacity", for: duration) {
            PlayerArtworkView.pictureOpacity(tallness: tallness * moment($0).progress)
        }
    }

    private func animate(_ spring: PlayerSpring, velocity: CGFloat = 0, _ changes: @escaping () -> Void) {
        UIView.animate(
            springDuration: spring.response, bounce: 1 - spring.damping, initialSpringVelocity: velocity,
            options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
    }

    /// Full screen and still: only the player itself is left to draw.
    private func rest() {
        artwork?.land()
        artwork = nil
        for view in [glass, row, whiteRow] { view.isHidden = true }
        for view in [backdrop, content] { view.alpha = 1 }
        card.layer.cornerRadius = 0
    }
}

/// The mini player without its cover, drawn on the card while it changes size.
@MainActor
final class MiniPlayerRow: UIView {
    let title: UIView
    let buttons: UIView

    init(title: UIView, buttons: UIView) {
        self.title = title
        self.buttons = buttons
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        for view in [title, buttons] {
            view.backgroundColor = .clear
            addSubview(view)
        }
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func fit(to size: CGSize, layout: MiniPlayerAnchor.Layout) {
        guard bounds.size != size else { return }
        UIView.performWithoutAnimation {
            frame = CGRect(origin: .zero, size: size)
            let inset = layout.titleInset, width = layout.buttonsWidth
            title.frame = CGRect(
                x: inset, y: 0, width: max(0, size.width - inset - width - layout.spacing), height: size.height)
            buttons.frame = CGRect(x: size.width - width, y: 0, width: width, height: size.height)
        }
    }

    /// Keeps the buttons at the end of a card this wide.
    func place(in width: CGFloat) {
        buttons.center.x = width - buttons.bounds.width / 2
    }
}

/// The bar at the top of the player that shows it can be pulled down.
struct PlayerHandle: UIViewRepresentable {
    let color: Color

    func makeUIView(context: Context) -> PlayerHandleView {
        let view = PlayerHandleView()
        view.isUserInteractionEnabled = false
        view.cornerConfiguration = .capsule()
        return view
    }

    func updateUIView(_ view: PlayerHandleView, context: Context) {
        view.backgroundColor = UIColor(color)
    }
}

final class PlayerHandleView: UIView {}

private extension UIView {
    func firstSubview<Kind: UIView>(of kind: Kind.Type) -> Kind? {
        for view in subviews {
            if let match = view as? Kind ?? view.firstSubview(of: kind) { return match }
        }
        return nil
    }

    func isVisible(in ancestor: UIView) -> Bool {
        var view: UIView? = superview
        while let current = view, current !== ancestor {
            if current.alpha < 0.01 { return false }
            view = current.superview
        }
        return true
    }
}
