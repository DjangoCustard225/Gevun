import Combine
import GevunCore
import SwiftUI
import UIKit

/// Synced lyrics that flow with the song. Every line follows on its own spring, and lines further ahead
/// react a little later. Core Animation runs the springs, so they stay smooth whatever the app is doing.
struct SyncedLyrics: UIViewRepresentable {
    let lyrics: StructuredLyrics
    /// Changes whenever `lyrics` does.
    let edition: Int
    let isVisible: Bool
    let player: PlayerStore
    @Binding var isScrolled: Bool

    func makeUIView(context: Context) -> SyncedLyricsView { SyncedLyricsView(player: player) }

    func updateUIView(_ view: SyncedLyricsView, context: Context) {
        view.onScrolled = { isScrolled = $0 }
        view.show(lyrics, edition: edition)
        view.isShowing = isVisible
    }
}

final class SyncedLyricsView: UIScrollView, UIScrollViewDelegate {
    /// Where the current line rests, as a fraction of the height. The first lines start at the top and light
    /// up on their way down to it, so a song never opens on an empty space.
    private static let focus: CGFloat = 0.36
    private static let lineGap: CGFloat = 22
    /// Lines light up a touch early, which reads as exactly on time.
    private static let lead = 0.18
    /// After scrolling by hand, the lyrics wait this long before following the song again.
    private static let handsOff: TimeInterval = 4

    private let player: PlayerStore
    private var subscriptions: Set<AnyCancellable> = []
    private var edition: Int?
    private var cues: [LyricCue] = []
    private var rows: [UIView] = []
    private var current: Int?
    /// Off while the lyrics are scrolled by hand.
    private var following = true
    private var lastTouched = Date.distantPast
    private var measured = CGSize.zero
    private var nextLine: DispatchWorkItem?
    private var isScrolled = false
    /// Told whether there are lyrics above the top edge.
    var onScrolled: (Bool) -> Void = { _ in }

    /// Hidden lyrics keep up with the song without animating.
    var isShowing = false {
        didSet {
            guard isShowing != oldValue else { return }
            // Closed while scrolled away: go back to the current line for next time.
            following = true
            update(at: player.elapsed, animated: false)
            follow(animated: false)
            light(animated: false)
        }
    }

    init(player: PlayerStore) {
        self.player = player
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .clear
        showsVerticalScrollIndicator = false
        alwaysBounceVertical = true
        scrollsToTop = false
        contentInsetAdjustmentBehavior = .never
        player.$elapsed.removeDuplicates().sink { [weak self] in self?.update(at: $0, animated: true) }
            .store(in: &subscriptions)
        player.$isPlaying.removeDuplicates().sink { [weak self] in self?.playingChanged($0) }
            .store(in: &subscriptions)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: Self, _: UITraitCollection) in
            view.measured = .zero
            view.setNeedsLayout()
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ lyrics: StructuredLyrics, edition: Int) {
        guard self.edition != edition else { return }
        self.edition = edition
        nextLine?.cancel()
        rows.forEach { $0.removeFromSuperview() }
        cues = lyrics.cues
        rows = cues.map { cue in
            guard let text = cue.text else { return LyricPause() }
            let row = LyricRow(text: text)
            row.addAction(UIAction { [weak self] _ in self?.select(cue) }, for: .touchUpInside)
            return row
        }
        rows.forEach(addSubview)
        current = nil
        following = true
        measured = .zero
        update(at: player.elapsed, animated: false)
        light(animated: false)
        setNeedsLayout()
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != measured, bounds.width > 0, bounds.height > 0 else { return }
        if bounds.width != measured.width { layoutRows() }
        measured = bounds.size
        contentInset.top = NowPlayingView.panelFade
        // The last line can rest where the current one does.
        contentInset.bottom = rows.isEmpty ? 0 : max(0, resting(rows.count - 1) + bounds.height - contentSize.height)
        follow(animated: false)
    }

    private func layoutRows() {
        let margin = NowPlayingView.panelMargin, width = max(0, bounds.width - 2 * margin)
        let size = UIFontMetrics(forTextStyle: .title1)
            .scaledValue(for: min(40, max(26, width / 12.6)), compatibleWith: traitCollection)
        var top: CGFloat = 0
        for row in rows {
            let height: CGFloat
            if let row = row as? LyricRow {
                height = row.fit(size: size, width: width)
            } else {
                height = (size * 1.1).rounded()
                (row as? LyricPause)?.dotSize = size * 0.34
            }
            // Not `frame`, which would undo a line's transform.
            row.bounds.size = CGSize(width: width, height: height)
            row.center = CGPoint(x: margin + width / 2, y: top + height / 2)
            top += height + Self.lineGap
        }
        contentSize = CGSize(width: bounds.width, height: max(0, top - Self.lineGap))
    }

    /// The scroll position with the first line at the top. The dots of an intro give up their space once it's over.
    private var top: CGFloat {
        let introIsOver = cues.count > 1 && cues[0].text == nil && (current ?? 0) > 0
        return (introIsOver ? rows[1].frame.minY : 0) - NowPlayingView.panelFade
    }

    /// The scroll position that puts a line where the current one rests.
    private func resting(_ index: Int) -> CGFloat {
        let row = rows[index], line = (rows.first { $0 is LyricRow } as? LyricRow)?.lineHeight ?? 0
        let offset = row.frame.minY + min(row.bounds.height, line * 2) / 2 - bounds.height * Self.focus
        return max(top, offset.rounded())
    }

    // MARK: Following the song

    private func update(at seconds: Double, animated: Bool) {
        guard !cues.isEmpty else { return }
        let animated = animated && isShowing, now = seconds + Self.lead
        if !following, player.isPlaying, !isTracking, !isDecelerating,
            Date().timeIntervalSince(lastTouched) >= Self.handsOff
        {
            following = true
            follow(animated: animated)
            light(animated: animated)
        }
        var index = cues.index(at: now)
        // The clock can read slightly behind the moment a line was due.
        if let current, index == (current == 0 ? nil : current - 1), cues[current].start - now < 0.06 {
            index = current
        }
        if index != current {
            (current.map { rows[$0] } as? LyricPause)?.isActive = false
            current = index
            follow(animated: animated)
            light(animated: animated)
        }
        if let current, let pause = rows[current] as? LyricPause {
            pause.isActive = isShowing && player.isPlaying && !UIAccessibility.isReduceMotionEnabled
            pause.show(cues[current].progress(at: now), animated: animated)
        }
        schedule(after: seconds)
    }

    /// The clock only ticks ten times a second, so a line due before its next tick gets a timer.
    private func schedule(after seconds: Double) {
        nextLine?.cancel()
        nextLine = nil
        let next = (current ?? -1) + 1
        guard isShowing, player.isPlaying, next < cues.count else { return }
        let due = cues[next].start - Self.lead, wait = due - seconds
        guard wait > 0, wait < 0.15 else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.update(at: due, animated: true) }
        }
        nextLine = item
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: item)
    }

    private func playingChanged(_ playing: Bool) {
        if !playing { nextLine?.cancel() }
        (current.map { rows[$0] } as? LyricPause)?.isActive =
            playing && isShowing && !UIAccessibility.isReduceMotionEnabled
    }

    /// Scrolls to the current line at once, then lets every line catch up from where it was.
    private func follow(animated: Bool) {
        guard following, measured != .zero, !rows.isEmpty else { return }
        let old = contentOffset.y, new = resting(current ?? 0), distance = new - old
        guard abs(distance) > 0.5 else { return }
        let animated = animated && !UIAccessibility.isReduceMotionEnabled
        setContentOffset(CGPoint(x: 0, y: new), animated: false)
        guard animated else {
            rows.forEach { $0.layer.removeAllAnimations() }
            return
        }
        for (index, row) in rows.enumerated() {
            // Lines that are out of sight before and after go straight to their place.
            let frame = row.frame.insetBy(dx: 0, dy: -200)
            guard
                frame.maxY > old && frame.minY < old + bounds.height
                    || frame.maxY > new && frame.minY < new + bounds.height
            else { continue }
            let lag = CGFloat(min(9, max(0, index - (current ?? 0))))
            let spring = CASpringAnimation(keyPath: "position.y")
            spring.stiffness = 150 / (1 + lag * 0.16)
            spring.damping = 2 * spring.stiffness.squareRoot() * 0.92
            spring.fromValue = distance
            spring.toValue = 0
            // Added to any spring still running, so lines that change quickly stay fluid.
            spring.isAdditive = true
            spring.duration = spring.settlingDuration
            row.layer.add(spring, forKey: nil)
        }
    }

    /// Lines get quieter with their distance from the current one. While scrolling by hand all can be read.
    private func light(animated: Bool) {
        let changes = { [self] in
            for (index, row) in rows.enumerated() {
                let far = CGFloat(max(0, abs(index - (current ?? 0)) - 1))
                (row as? LyricRow)?.light = index == current ? 1 : following ? max(0.14, 0.44 - far * 0.045) : 0.62
                if index == current {
                    row.accessibilityTraits.insert(.selected)
                } else {
                    row.accessibilityTraits.remove(.selected)
                }
                if let pause = row as? LyricPause, index != current {
                    pause.show(index < current ?? 0 ? 1 : 0, animated: animated)
                }
            }
        }
        if animated {
            UIView.animate(
                springDuration: 0.57, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState],
                animations: changes)
        } else {
            UIView.performWithoutAnimation(changes)
        }
    }

    // MARK: Touch

    private func select(_ cue: LyricCue) {
        following = true
        light(animated: true)
        player.seek(cue.start)
        follow(animated: true)
    }

    override func touchesShouldCancel(in view: UIView) -> Bool { true }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let scrolled = contentOffset.y > top + 4
        guard scrolled != isScrolled else { return }
        isScrolled = scrolled
        // This can happen while SwiftUI is updating, when its state can't change.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            onScrolled(isScrolled)
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        lastTouched = Date()
        guard following else { return }
        following = false
        light(animated: true)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { lastTouched = Date() }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { lastTouched = Date() }
}

/// A line of lyrics. Tapping it plays the song from there.
private final class LyricRow: UIControl {
    private let label = UILabel()
    private(set) var lineHeight: CGFloat = 0
    var light: CGFloat = 1 { didSet { label.alpha = isHighlighted ? 1 : light } }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            UIView.animate(withDuration: 0.15, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.label.alpha = self.isHighlighted ? 1 : self.light
            }
        }
    }

    init(text: String) {
        super.init(frame: .zero)
        label.text = text
        label.numberOfLines = 0
        addSubview(label)
        isAccessibilityElement = true
        accessibilityLabel = text
        accessibilityTraits = .button
        accessibilityHint = "Seek to this line"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Sets the text in a size and returns its height.
    func fit(size: CGFloat, width: CGFloat) -> CGFloat {
        lineHeight = (size * 1.28).rounded()
        let font = UIFont.systemFont(ofSize: size, weight: .bold), style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        style.lineBreakStrategy = .standard
        label.attributedText = NSAttributedString(
            string: label.text ?? "",
            attributes: [
                .font: font, .foregroundColor: UIColor.white, .paragraphStyle: style,
                .baselineOffset: (lineHeight - font.lineHeight) / 2,
            ])
        return label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
    }
}

/// Three dots that fill one after another through a long pause, breathing while they do.
private final class LyricPause: UIView {
    private let dots = (0..<3).map { _ in UIView() }
    var dotSize: CGFloat = 10 { didSet { setNeedsLayout() } }

    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            for dot in dots {
                let scale = dot.layer.presentation()?.value(forKeyPath: "transform.scale") as? CGFloat ?? 1
                dot.layer.removeAnimation(forKey: "breath")
                let breath = CABasicAnimation(keyPath: "transform.scale")
                breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                if isActive {
                    breath.fromValue = 1
                    breath.toValue = 1.18
                    breath.duration = 1.5
                    breath.autoreverses = true
                    breath.repeatCount = .infinity
                } else {
                    breath.fromValue = scale
                    breath.toValue = 1
                    breath.duration = 0.3
                }
                dot.layer.add(breath, forKey: "breath")
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for dot in dots {
            dot.backgroundColor = .white
            dot.alpha = 0.2
            addSubview(dot)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let step = dotSize * 1.92, rightToLeft = effectiveUserInterfaceLayoutDirection == .rightToLeft
        for (index, dot) in dots.enumerated() {
            let x = dotSize * 0.6 + CGFloat(index) * step
            dot.bounds.size = CGSize(width: dotSize, height: dotSize)
            dot.center = CGPoint(x: rightToLeft ? bounds.width - x : x, y: bounds.midY)
            dot.layer.cornerRadius = dotSize / 2
        }
    }

    func show(_ progress: Double, animated: Bool) {
        let changes = { [self] in
            for (index, dot) in dots.enumerated() {
                dot.alpha = 0.2 + 0.75 * min(1, max(0, progress * 3 - Double(index)))
            }
            // They leave just before the words return.
            alpha = 1 - min(1, max(0, (progress - 0.96) / 0.04))
        }
        if animated {
            UIView.animate(
                withDuration: 0.15, delay: 0, options: [.curveLinear, .allowUserInteraction, .beginFromCurrentState],
                animations: changes)
        } else {
            UIView.performWithoutAnimation(changes)
        }
    }
}
