import Combine
import CoreImage
import GevunCore
import SwiftUI
import UIKit

/// Synced lyrics that flow with the song like Apple Music's, whose motion was measured frame by frame. Every
/// line follows on the same spring, each a moment after the one above. Core Animation runs the springs, so
/// they stay smooth whatever the app is doing.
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
    /// How far below the top edge the current line rests, in lines of text. The first lines start at the top
    /// and light up on their way down to it, so a song never opens on an empty space.
    private static let focus: CGFloat = 1.8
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
            let row = LyricRow(text: text, words: cue.words)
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
        hideDistantRows()
        softenNearRows()
    }

    private func layoutRows() {
        let margin = NowPlayingView.panelMargin, width = max(0, bounds.width - 2 * margin)
        let size = UIFontMetrics(forTextStyle: .title1)
            .scaledValue(for: min(48, max(28, width / 11)), compatibleWith: traitCollection)
        let gap = (size * 0.95).rounded()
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
            top += height + gap
        }
        contentSize = CGSize(width: bounds.width, height: max(0, top - gap))
    }

    /// The scroll position with the first line at the top. The dots of an intro give up their space once it's over.
    private var top: CGFloat {
        let introIsOver = cues.count > 1 && cues[0].text == nil && (current ?? 0) > 0
        return (introIsOver ? rows[1].frame.minY : 0) - NowPlayingView.panelFade
    }

    /// The scroll position that puts a line where the current one rests.
    private func resting(_ index: Int) -> CGFloat {
        let line = (rows.first { $0 is LyricRow } as? LyricRow)?.lineHeight ?? 0
        return max(top, (rows[index].frame.minY - line * Self.focus).rounded())
    }

    /// Leaves out lines more than a screen away, so the system needn't draw or animate a whole song at once.
    /// VoiceOver can only reach lines that are there.
    private func hideDistantRows() {
        let near = bounds.insetBy(dx: 0, dy: -bounds.height), all = UIAccessibility.isVoiceOverRunning
        for row in rows {
            let hidden = !all && (row.center.y + row.bounds.height / 2 < near.minY || row.center.y > near.maxY)
            if row.isHidden != hidden { row.isHidden = hidden }
        }
    }

    /// Has the lines on screen ready to blur, and the others give up their pictures.
    private func softenNearRows() {
        guard following else { return }
        let near = bounds.insetBy(dx: 0, dy: -bounds.height / 2)
        for case let row as LyricRow in rows { row.isSoftened = near.intersects(row.frame) }
    }

    // MARK: Following the song

    private func update(at seconds: Double, animated: Bool) {
        guard !cues.isEmpty else { return }
        let animated = animated && isShowing
        if !following, player.isPlaying, !isTracking, !isDecelerating,
            Date().timeIntervalSince(lastTouched) >= Self.handsOff
        {
            following = true
            follow(animated: animated)
            light(animated: animated)
        }
        var index = cues.index(at: seconds)
        // The clock can read slightly behind the moment a line was due.
        if let current, index == (current == 0 ? nil : current - 1), cues[current].arrival - seconds < 0.06 {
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
            pause.show(cues[current].progress(at: seconds + LyricCue.lead), animated: animated)
        }
        sing(at: seconds, playing: player.isPlaying)
        schedule(after: seconds)
    }

    private func sing(at seconds: Double, playing: Bool) {
        (current.map { rows[$0] } as? LyricRow)?.sing(at: seconds, playing: playing && isShowing)
    }

    /// The clock only ticks ten times a second, so a line due before its next tick gets a timer.
    private func schedule(after seconds: Double) {
        nextLine?.cancel()
        nextLine = nil
        let next = (current ?? -1) + 1
        guard isShowing, player.isPlaying, next < cues.count else { return }
        let due = cues[next].arrival, wait = due - seconds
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
        sing(at: player.elapsed, playing: playing)
    }

    /// Scrolls to the current line at once, then lets every line catch up from where it was.
    private func follow(animated: Bool) {
        guard following, measured != .zero, !rows.isEmpty else { return }
        let old = contentOffset.y, new = resting(current ?? 0), distance = new - old
        guard abs(distance) > 0.5 else { return }
        let animated = animated && !UIAccessibility.isReduceMotionEnabled
        setContentOffset(CGPoint(x: 0, y: new), animated: false)
        hideDistantRows()
        softenNearRows()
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
            let spring = CASpringAnimation(keyPath: "position.y")
            spring.stiffness = 72
            spring.damping = 13.2
            // Lines below the current one set off one after another, and wait where they were until then.
            spring.beginTime =
                row.layer.convertTime(CACurrentMediaTime(), from: nil) + 0.05 * Double(max(0, index - (current ?? 0)))
            spring.fillMode = .backwards
            spring.fromValue = distance
            spring.toValue = 0
            // Added to any spring still running, so lines that change quickly stay fluid.
            spring.isAdditive = true
            spring.duration = spring.settlingDuration
            row.layer.add(spring, forKey: nil)
        }
    }

    /// Only the current line is bright and sharp. The next one is a little out of focus and the rest more so.
    /// While scrolling by hand all can be read.
    private func light(animated: Bool) {
        func light(_ hidden: Bool) {
            for (index, row) in rows.enumerated() where row.isHidden == hidden {
                let ahead = index - (current ?? -1)
                (row as? LyricRow)?.look =
                    ahead == 0
                    ? .current
                    : !following ? .init(light: 0.62) : .init(light: ahead > 0 ? 0.36 : 0.3, blur: ahead == 1 ? 1 : 2)
                if index == current {
                    row.accessibilityTraits.insert(.selected)
                } else {
                    row.accessibilityTraits.remove(.selected)
                }
                if let pause = row as? LyricPause, index != current {
                    pause.show(index < current ?? 0 ? 1 : 0, animated: animated && !hidden)
                }
            }
        }
        UIView.performWithoutAnimation { light(true) }
        if animated {
            UIView.animate(
                springDuration: 0.35, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]
            ) { light(false) }
        } else {
            UIView.performWithoutAnimation { light(false) }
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
        if isTracking || isDecelerating { hideDistantRows() }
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
    struct Look: Equatable {
        static let current = Look(light: 1, isCurrent: true)
        var light: CGFloat
        /// 0 for sharp, or which of the blurred pictures shows.
        var blur = 0
        var isCurrent = false
    }

    /// How bright the words of the current line are before they're sung.
    private static let unsung: CGFloat = 0.5

    private let text: String
    private let words: [LyricCue.Word]
    private let label = UILabel()
    /// The same text again, uncovered as it's sung. Only for lines whose words have times.
    private var sung: SungText?
    private var pictures: [UIImageView] = []
    private var softening: Task<Void, Never>?
    private var type: LyricType?
    var lineHeight: CGFloat { type?.lineHeight ?? 0 }

    var look = Look(light: 1) {
        didSet {
            guard look != oldValue else { return }
            if look.isCurrent, !words.isEmpty, sung == nil { addSungText() }
            apply()
        }
    }

    /// Whether the line has its blurred pictures, which take up memory.
    var isSoftened = false {
        didSet {
            guard isSoftened != oldValue else { return }
            soften()
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            UIView.animate(withDuration: 0.15, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.apply()
            }
        }
    }

    init(text: String, words: [LyricCue.Word]) {
        self.text = text
        self.words = words
        super.init(frame: .zero)
        label.numberOfLines = 0
        addSubview(label)
        isAccessibilityElement = true
        accessibilityLabel = text
        accessibilityTraits = .button
        accessibilityHint = "Seek to this line"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        let blur = isHighlighted || look.blur > pictures.count ? 0 : look.blur
        let isSinging = look.isCurrent && sung != nil
        label.alpha = blur > 0 ? 0 : isHighlighted ? 1 : isSinging ? Self.unsung : look.light
        for (index, picture) in pictures.enumerated() { picture.alpha = blur == index + 1 ? look.light : 0 }
        sung?.alpha = isSinging ? 1 : 0
    }

    /// Sets the text in a size and returns its height.
    func fit(size: CGFloat, width: CGFloat) -> CGFloat {
        let type = LyricType(text: text, size: size, width: width)
        self.type = type
        label.attributedText = type.attributed
        if sung != nil {
            sung?.removeFromSuperview()
            sung = nil
            if look.isCurrent { addSungText() }
        }
        soften()
        apply()
        return type.height
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
        sung?.frame = bounds
    }

    // MARK: Words

    private func addSungText() {
        guard let type else { return }
        let sung = SungText(type: type, words: words)
        UIView.performWithoutAnimation {
            sung.frame = CGRect(x: 0, y: 0, width: type.width, height: type.height)
            sung.alpha = 0
            addSubview(sung)
        }
        self.sung = sung
    }

    func sing(at seconds: Double, playing: Bool) { sung?.sing(at: seconds, playing: playing) }

    // MARK: Blur

    /// Draws the blurred pictures off the main thread. The sharp text stands in until they're there.
    private func soften() {
        softening?.cancel()
        pictures.forEach { $0.removeFromSuperview() }
        pictures = []
        guard isSoftened, let type else {
            apply()
            return
        }
        softening = Task { [weak self] in
            let blurred = await type.blurred()
            guard !Task.isCancelled, let self else { return }
            pictures = blurred.map { picture in
                let view = UIImageView(image: picture.image)
                view.frame = CGRect(x: 0, y: 0, width: type.width, height: type.height)
                    .insetBy(dx: -picture.margin, dy: -picture.margin)
                view.alpha = 0
                self.addSubview(view)
                return view
            }
            UIView.animate(withDuration: 0.2, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.apply()
            }
        }
    }
}

/// How a line of lyrics is set. It breaks the lines itself, so the sharp text, the blurred pictures and the
/// words as they're sung all agree on where each word is.
private struct LyricType: Sendable {
    let size: CGFloat
    let width: CGFloat
    let lineHeight: CGFloat
    let height: CGFloat
    /// The text with a break at the end of each line.
    private let broken: String

    init(text: String, size: CGFloat, width: CGFloat) {
        self.size = size
        self.width = width
        lineHeight = (size * 1.28).rounded()
        var lines: [String] = []
        Self.layout(text, size: size, width: width) { layout, storage in
            layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) {
                _, _, _, glyphs, _ in
                let line = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                lines.append((storage.string as NSString).substring(with: line).trimmingCharacters(in: .whitespaces))
            }
        }
        broken = lines.joined(separator: "\u{2028}")
        height = lineHeight * CGFloat(max(1, lines.count))
    }

    var attributed: NSAttributedString { NSAttributedString(string: broken, attributes: Self.attributes(size: size)) }

    private static func attributes(size: CGFloat) -> [NSAttributedString.Key: Any] {
        let font = UIFont.systemFont(ofSize: size, weight: .bold), style = NSMutableParagraphStyle()
        let lineHeight = (size * 1.28).rounded()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        style.lineBreakStrategy = .standard
        return [
            .font: font, .foregroundColor: UIColor.white, .paragraphStyle: style,
            .baselineOffset: (lineHeight - font.lineHeight) / 2,
        ]
    }

    private static func layout(
        _ text: String, size: CGFloat, width: CGFloat, read: (NSLayoutManager, NSTextStorage) -> Void
    ) {
        let storage = NSTextStorage(string: text, attributes: attributes(size: size))
        let layout = NSLayoutManager()
        // A little narrower than the label, which must not break a line again.
        let container = NSTextContainer(size: CGSize(width: max(1, width - 1), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        read(layout, storage)
    }

    /// A stretch of one line, and when it's sung.
    struct Sweep {
        var line: Int
        var left: CGFloat
        var right: CGFloat
        var start: Double
        var end: Double
    }

    /// Where on each line the words are. A word broken across lines shares out its time by width.
    func sweeps(of words: [LyricCue.Word]) -> [Sweep] {
        var sweeps: [Sweep] = []
        Self.layout(words.map(\.text).joined(), size: size, width: width) { layout, _ in
            guard let container = layout.textContainers.first else { return }
            var location = 0
            for word in words {
                let length = word.text.utf16.count
                let range = NSRange(location: location, length: length)
                location += length
                var pieces: [Sweep] = []
                layout.enumerateLineFragments(
                    forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                ) { fragment, _, _, line, _ in
                    let glyphs = NSIntersectionRange(
                        line, layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil))
                    guard glyphs.length > 0 else { return }
                    let box = layout.boundingRect(forGlyphRange: glyphs, in: container)
                    pieces.append(
                        Sweep(
                            line: Int((fragment.midY / lineHeight).rounded(.down)), left: box.minX, right: box.maxX,
                            start: 0, end: 0))
                }
                let total = max(1, pieces.reduce(0) { $0 + $1.right - $1.left })
                var time = word.start
                for var piece in pieces {
                    piece.start = time
                    time += (word.end - word.start) * (piece.right - piece.left) / total
                    piece.end = time
                    sweeps.append(piece)
                }
            }
        }
        return sweeps
    }

    struct Picture: Sendable {
        let image: UIImage
        /// How far the blur reaches past the text.
        let margin: CGFloat
    }

    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    /// The line slightly out of focus, and more so.
    @concurrent func blurred() async -> [Picture] {
        var pictures: [Picture] = []
        for radius in [size * 0.035, size * 0.075] {
            guard !Task.isCancelled else { return [] }
            let format = UIGraphicsImageRendererFormat()
            // Blurred text needs few pixels.
            format.scale = radius < 2 ? 2 : 1
            format.preferredRange = .standard
            let margin = (radius * 3).rounded(.up)
            let frame = CGRect(x: 0, y: 0, width: width + 2 * margin, height: height + 2 * margin)
            let sharp = UIGraphicsImageRenderer(size: frame.size, format: format).image { _ in
                attributed.draw(
                    with: frame.insetBy(dx: margin, dy: margin), options: .usesLineFragmentOrigin, context: nil)
            }
            guard let input = CIImage(image: sharp),
                let output = Self.context.createCGImage(
                    input.applyingGaussianBlur(sigma: radius * format.scale), from: input.extent)
            else { return [] }
            pictures.append(
                Picture(image: UIImage(cgImage: output, scale: format.scale, orientation: .up), margin: margin))
        }
        return pictures
    }
}

/// The current line in full brightness, uncovered from word to word behind a soft edge. Core Animation moves
/// the edge, one for each line of text.
private final class SungText: UILabel {
    private struct Line {
        let edge: CAGradientLayer
        /// Where the edge is at the start and end of each word.
        let stops: [(time: Double, x: CGFloat)]
    }
    private var lines: [Line] = []
    /// When the song would have started for the edges to be where they are. Nil while they stand still.
    private var origin: CFTimeInterval?

    init(type: LyricType, words: [LyricCue.Word]) {
        super.init(frame: .zero)
        numberOfLines = 0
        attributedText = type.attributed
        let mask = CALayer(), width = type.width, softness = type.size * 0.45
        mask.frame = CGRect(x: 0, y: 0, width: width, height: type.height)
        let sweeps = type.sweeps(of: words)
        let rightToLeft =
            words.lazy.flatMap(\.text.unicodeScalars).first(where: \.properties.isAlphabetic).map {
                // Hebrew, Arabic and the scripts around them.
                (0x590...0x8FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value)
            } ?? false
        // Everything below runs from left to right, seen in a mirror if need be.
        if rightToLeft { mask.transform = CATransform3DMakeScale(-1, 1, 1) }
        for sweeps in Dictionary(grouping: sweeps, by: \.line).sorted(by: { $0.key < $1.key }).map(\.value) {
            let edge = CAGradientLayer(), line = CGFloat(sweeps[0].line)
            edge.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
            edge.locations = [0, NSNumber(value: Double(width / (width + softness))), 1]
            edge.startPoint = CGPoint(x: 0, y: 0.5)
            edge.endPoint = CGPoint(x: 1, y: 0.5)
            edge.anchorPoint = .zero
            edge.bounds = CGRect(x: 0, y: 0, width: width + softness, height: type.lineHeight)
            edge.position.y = line * type.lineHeight
            mask.addSublayer(edge)
            let spans = sweeps.map { rightToLeft ? (width - $0.right, width - $0.left) : ($0.left, $0.right) }
            let left = spans.map(\.0).min() ?? 0, right = max(left + 1, spans.map(\.1).max() ?? 0)
            // The soft edge starts out just before the line and ends up just past it.
            func position(_ x: CGFloat) -> CGFloat {
                x - width - softness * (1 - (x - left) / (right - left))
            }
            let stops = zip(sweeps, spans).flatMap { sweep, span in
                [(time: sweep.start, x: position(span.0)), (time: sweep.end, x: position(span.1))]
            }
            lines.append(Line(edge: edge, stops: stops))
        }
        layer.mask = mask
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func sing(at seconds: Double, playing: Bool) {
        let now = CACurrentMediaTime()
        // The edges keep their own time, corrected only once they drift from the song.
        if playing, let origin, abs(now - origin - seconds) < 0.12 { return }
        if !playing, origin == nil, layer.mask?.value(forKey: "still") as? Double == seconds { return }
        origin = playing ? now - seconds : nil
        layer.mask?.setValue(playing ? nil : seconds, forKey: "still")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for line in lines {
            line.edge.position.x = Self.position(in: line.stops, at: seconds)
            line.edge.removeAnimation(forKey: "sing")
            guard playing, let first = line.stops.first, let last = line.stops.last, last.time > first.time,
                seconds < last.time
            else { continue }
            let length = last.time - first.time
            let sing = CAKeyframeAnimation(keyPath: "position.x")
            sing.values = line.stops.map(\.x)
            sing.keyTimes = line.stops.map { NSNumber(value: ($0.time - first.time) / length) }
            sing.duration = length
            sing.beginTime = line.edge.convertTime(now, from: nil) + first.time - seconds
            sing.fillMode = .both
            sing.isRemovedOnCompletion = false
            line.edge.add(sing, forKey: "sing")
        }
        CATransaction.commit()
    }

    private static func position(in stops: [(time: Double, x: CGFloat)], at seconds: Double) -> CGFloat {
        guard let next = stops.firstIndex(where: { $0.time > seconds }) else { return stops.last?.x ?? 0 }
        guard next > 0 else { return stops[0].x }
        let from = stops[next - 1], to = stops[next]
        return from.x + (to.x - from.x) * (seconds - from.time) / (to.time - from.time)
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
                    // Otherwise iOS drops it when the app goes to the background.
                    breath.isRemovedOnCompletion = false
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
