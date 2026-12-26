import GevunCore
import SwiftUI
import UIKit

/// How something moves from 0 to 1 over time. Core Animation plays these in the system's render process, so
/// they stay smooth while the app is busy, such as when it starts the audio.
struct MotionCurve {
    let duration: Double
    let progress: (Double) -> Double

    static func spring(response: Double, damping: Double, duration: Double) -> MotionCurve {
        let spring = PlayerSpring(response: response, damping: damping)
        return MotionCurve(duration: duration) { 1 - spring.remaining(at: $0) }
    }

    static let symbol = spring(response: 0.46, damping: 0.63, duration: 0.9)
}

extension UIView {
    /// The scale on screen right now, which differs from the final one during an animation.
    private var visibleScale: CGFloat { (layer.presentation() ?? layer).transform.m11 }

    /// Scales to `target`, starting from what's on screen.
    func scale(to target: CGFloat, along curve: MotionCurve, delay: Double = 0) {
        let start = Double(visibleScale), change = Double(target) - start
        let animation = CAKeyframeAnimation(keyPath: "transform.scale")
        let frames = Int(curve.duration * 120)
        animation.values = (0...frames).map { start + change * curve.progress(Double($0) / 120) }
        animation.duration = curve.duration
        play(animation, delay: delay)
        transform = CGAffineTransform(scaleX: target, y: target)
    }

    func scale(to target: CGFloat, over duration: Double, _ timing: CAMediaTimingFunctionName) {
        let animation = CABasicAnimation(keyPath: "transform.scale")
        animation.fromValue = visibleScale
        animation.toValue = target
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: timing)
        play(animation, delay: 0)
        transform = CGAffineTransform(scaleX: target, y: target)
    }

    /// Fades to `target`, from what's on screen unless told otherwise.
    func fade(
        from start: Float? = nil, to target: CGFloat, over duration: Double, _ timing: CAMediaTimingFunctionName,
        delay: Double = 0
    ) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = start ?? (layer.presentation() ?? layer).opacity
        animation.toValue = target
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: timing)
        play(animation, delay: delay)
        alpha = target
    }

    private func play(_ animation: CAPropertyAnimation, delay: Double) {
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        if delay > 0 {
            animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
            animation.fillMode = .backwards
        }
        layer.add(animation, forKey: animation.keyPath)
    }
}

extension CALayer {
    /// Plays a value worked out for every moment in advance, then stays where it ends.
    func follow(_ keyPath: String, for duration: Double, _ value: (Double) -> Double) {
        let values = (0...Int(duration * 120)).map { value(Double($0) / 120) }
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.duration = duration
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        add(animation, forKey: keyPath)
        setValue(values.last, forKeyPath: keyPath)
    }
}

extension CATransaction {
    /// Runs `completion` once every animation started in `animations` has ended or been replaced.
    @MainActor
    static func play(_ animations: () -> Void, completion: @escaping @MainActor () -> Void) {
        begin()
        setCompletionBlock { MainActor.assumeIsolated { completion() } }
        animations()
        commit()
    }
}
