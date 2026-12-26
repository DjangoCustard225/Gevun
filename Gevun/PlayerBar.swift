import UIKit

/// The rounded bar behind the player's progress and volume sliders, sized and shaded like Apple Music's.
/// It grows and brightens under a finger.
class PlayerBar: UIControl {
    /// How much of the bar is filled, from 0 to 1.
    final var fraction: CGFloat = 0 { didSet { if fraction != oldValue { setNeedsLayout() } } }
    /// Off while the bar can't be dragged.
    final var draggable = true
    final private(set) var trackingCancelled = false
    final private(set) var scrubbing = false {
        didSet {
            guard scrubbing != oldValue else { return }
            setNeedsLayout()
            UIView.animate(
                springDuration: 0.3, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]
            ) { self.layoutIfNeeded() }
        }
    }
    final var tint = UIColor.white { didSet { if tint != oldValue { setNeedsLayout() } } }
    private let fill: CGFloat
    private let rail = UIView()
    private let progress = UIView()

    /// `fill` is the filled part's opacity at rest. The rail shows through it.
    init(fill: CGFloat, label: String) {
        self.fill = fill
        super.init(frame: .zero)
        // The filled part ends straight, and the rounded rail cuts off its corners.
        rail.clipsToBounds = true
        rail.isUserInteractionEnabled = false
        rail.addSubview(progress)
        addSubview(rail)
        isAccessibilityElement = true
        accessibilityLabel = label
        accessibilityTraits = [.adjustable]
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height: CGFloat = scrubbing ? 12 : 7
        rail.frame = CGRect(x: 0, y: bounds.midY - height / 2, width: bounds.width, height: height)
        rail.layer.cornerRadius = height / 2
        progress.frame = CGRect(x: 0, y: 0, width: bounds.width * min(1, max(0, fraction)), height: height)
        rail.backgroundColor = tint.withAlphaComponent(0.25)
        progress.backgroundColor = scrubbing ? .white.withAlphaComponent(0.95) : tint.withAlphaComponent(fill)
    }

    /// Follows the finger. `start` is where it landed.
    func drag(to x: CGFloat, from start: CGFloat) {}

    private var start: CGFloat = 0

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard draggable else { return false }
        start = touch.location(in: self).x
        trackingCancelled = false
        scrubbing = true
        sendActions(for: .editingDidBegin)
        drag(to: start, from: start)
        return true
    }
    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        drag(to: touch.location(in: self).x, from: start)
        return true
    }
    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        if let touch { drag(to: touch.location(in: self).x, from: start) }
        finish()
    }
    override func cancelTracking(with event: UIEvent?) {
        trackingCancelled = true
        finish()
    }
    private func finish() {
        scrubbing = false
        sendActions(for: .editingDidEnd)
    }

    /// Makes a change that isn't a drag, such as one from VoiceOver.
    final func adjust(_ change: () -> Void) {
        guard draggable else { return }
        trackingCancelled = false
        sendActions(for: .editingDidBegin)
        change()
        sendActions(for: .editingDidEnd)
    }
}
