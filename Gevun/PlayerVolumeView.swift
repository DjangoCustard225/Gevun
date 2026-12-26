import AVFAudio
import MediaPlayer
import SwiftUI

/// The system volume, laid out like Apple Music's.
struct PlayerVolumeView: View {
    @Environment(ArtworkAppearance.self) private var appearance

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "speaker.fill").frame(width: 25, alignment: .leading)
            VolumeSlider(tint: appearance.playerLowerTint)
            Image(systemName: "speaker.wave.3.fill").frame(width: 34, alignment: .trailing)
        }
        .font(.system(size: 14.4)).foregroundStyle(Color(appearance.playerLowerTint).opacity(0.64)).frame(height: 44)
    }
}

private struct VolumeSlider: UIViewRepresentable {
    let tint: UIColor

    func makeUIView(context: Context) -> VolumeControl { VolumeControl() }
    func updateUIView(_ control: VolumeControl, context: Context) { control.tint = tint }
}

/// Only Apple's own volume view may change the volume, so an invisible one does it for this bar. While
/// it's on screen, iOS also leaves out its own volume display.
private final class VolumeControl: PlayerBar {
    private let system = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 120, height: 30))
    private var systemSlider: UISlider? { system.subviews.lazy.compactMap { $0 as? UISlider }.first }
    private var observation: NSKeyValueObservation?
    private var settling: Task<Void, Never>?
    private var startFraction: CGFloat = 0

    init() {
        super.init(fill: 0.7, label: "Volume")
        accessibilityIdentifier = "player.volume"
        system.alpha = 0.001
        system.isUserInteractionEnabled = false
        system.accessibilityElementsHidden = true
        insertSubview(system, at: 0)
        addTarget(self, action: #selector(began), for: .editingDidBegin)
        addTarget(self, action: #selector(ended), for: .editingDidEnd)
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume) { [weak self] _, _ in
            Task { @MainActor in self?.refresh(animated: true) }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        // It also reports the volume buttons while the app's audio is off.
        systemSlider?.addTarget(self, action: #selector(systemChanged(_:)), for: .valueChanged)
        refresh(animated: false)
    }

    private func refresh(animated: Bool) {
        show(CGFloat(AVAudioSession.sharedInstance().outputVolume), animated: animated)
    }

    @objc private func systemChanged(_ slider: UISlider) { show(CGFloat(slider.value), animated: true) }

    private func show(_ volume: CGFloat, animated: Bool) {
        // Late news of the changes a drag has just made would pull the bar back.
        guard !scrubbing, settling == nil, volume != fraction else { return }
        fraction = volume
        updateAccessibility()
        guard animated, window != nil else { return }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.layoutIfNeeded()
        }
    }

    @objc private func began() {
        settling?.cancel()
        settling = nil
        startFraction = fraction
    }

    @objc private func ended() {
        settling = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            self?.settling = nil
            self?.refresh(animated: true)
        }
    }

    /// Moves with the finger instead of jumping to it, so a touch can't make the music suddenly loud.
    override func drag(to x: CGFloat, from start: CGFloat) {
        guard x != start || fraction != startFraction else { return }
        set(startFraction + (x - start) / max(1, bounds.width))
    }

    private func set(_ volume: CGFloat) {
        fraction = min(1, max(0, volume))
        systemSlider?.value = Float(fraction)
        updateAccessibility()
    }

    private func updateAccessibility() {
        accessibilityValue = Double(fraction).formatted(.percent.precision(.fractionLength(0)))
    }
    override func accessibilityIncrement() { adjust { set(fraction + 0.0625) } }
    override func accessibilityDecrement() { adjust { set(fraction - 0.0625) } }
}
