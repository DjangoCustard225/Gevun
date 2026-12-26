import SwiftUI
import UIKit

/// The cover as a soft, slowly turning wash of colour that darkens towards the bottom, like Apple Music's.
struct PlayerBackdrop: View {
    @Environment(ArtworkAppearance.self) private var appearance
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TurningGlow(image: appearance.glow, turns: interface.isPlaying && !reduceMotion)
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.58),
                        .init(color: Color(red: 0, green: 0.02, blue: 0.03).opacity(0.48), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
            .background(Color(white: 0.14)).clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Turned by Core Animation at a low frame rate, so it costs the app nothing while it plays.
private struct TurningGlow: UIViewRepresentable {
    let image: UIImage?
    let turns: Bool

    func makeUIView(context: Context) -> GlowView { GlowView() }
    func updateUIView(_ view: GlowView, context: Context) {
        view.show(image)
        view.turns = turns
    }

    final class GlowView: UIView {
        private let disc = UIView()
        private var picture: UIImageView?

        init() {
            super.init(frame: .zero)
            clipsToBounds = true
            addSubview(disc)
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.byValue = 2 * Double.pi
            turn.duration = 100
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            turn.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 15)
            disc.layer.add(turn, forKey: "turn")
            disc.layer.speed = 0
        }
        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        var turns = false {
            didSet {
                guard turns != oldValue else { return }
                let layer = disc.layer
                if turns {
                    let paused = layer.timeOffset
                    layer.speed = 1
                    layer.timeOffset = 0
                    layer.beginTime = 0
                    layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - paused
                } else {
                    let now = layer.convertTime(CACurrentMediaTime(), from: nil)
                    layer.speed = 0
                    layer.timeOffset = now
                }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // Large enough to cover the screen at every angle.
            let side = hypot(bounds.width, bounds.height)
            // Time stands still in the disc while the music is paused, so an animation there would never end.
            UIView.performWithoutAnimation {
                disc.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                disc.center = CGPoint(x: bounds.midX, y: bounds.midY)
            }
        }

        func show(_ image: UIImage?) {
            guard image !== picture?.image else { return }
            let old = picture, new = UIImageView(image: image)
            new.frame = disc.bounds
            new.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            new.layer.magnificationFilter = .linear
            disc.addSubview(new)
            picture = new
            guard let old, window != nil else {
                old?.removeFromSuperview()
                return
            }
            new.alpha = 0
            // The disc's clock may be stopped, so the fade runs on the view's own.
            UIView.transition(with: self, duration: 0.6, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                new.alpha = 1
                old.removeFromSuperview()
            }
        }
    }
}

extension UIImage {
    /// The cover as Apple Music colours its player: blurred almost flat, more saturated, darker, and about as
    /// bright all over, however light or dark parts of the cover are.
    func playerGlow() -> UIImage? {
        let side = 128
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: side, height: side)
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
        guard let input = CIImage(image: small) else { return nil }
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: 40).cropped(to: input.extent)
        guard let output = Self.colorContext.createCGImage(blurred, from: blurred.extent),
            var pixels = UIImage(cgImage: output).pixels(side: side)
        else { return nil }
        func light(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGFloat {
            max(0.01, 0.2126 * red + 0.7152 * green + 0.0722 * blue)
        }
        let mean = small.averageColor, overall = light(mean.red, mean.green, mean.blue)
        // Bright covers are darkened further, so white text stays readable.
        let dimming = min(0.55, 0.34 / overall)
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let red = CGFloat(pixels[offset]) / 255, green = CGFloat(pixels[offset + 1]) / 255
            let own = light(red, green, CGFloat(pixels[offset + 2]) / 255)
            let gain = dimming * pow(overall / own, 0.75)
            for channel in offset..<offset + 3 {
                let vivid = own + 1.45 * (CGFloat(pixels[channel]) / 255 - own)
                pixels[channel] = UInt8(min(1, max(0, vivid * gain)) * 255)
            }
        }
        return UIImage(pixels: pixels, side: side)
    }

    /// Works on the colours as they're stored, which is how Apple Music's measured values add up. Setting one up
    /// takes far longer than using it, so it's kept.
    private static let colorContext = CIContext(options: [.workingColorSpace: NSNull()])

    private convenience init?(pixels: [UInt8], side: Int) {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
            let image = CGImage(
                width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        self.init(cgImage: image)
    }

    /// Apple Music lights its quieter controls by adding to the colour behind them. This tint gives the same
    /// result when it's drawn translucent, where the background is `brightness` times the glow.
    func playerTint(over brightness: CGFloat) -> UIColor {
        let mean = averageColor
        func lit(_ value: CGFloat) -> CGFloat { min(1, value * brightness + 0.706) }
        return UIColor(red: lit(mean.red), green: lit(mean.green), blue: lit(mean.blue), alpha: 1)
    }

    private var averageColor: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        guard let pixels = pixels(side: 16) else { return (0, 0, 0) }
        var sums = [0, 0, 0]
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            for channel in 0..<3 { sums[channel] += Int(pixels[offset + channel]) }
        }
        let scale = CGFloat(pixels.count / 4 * 255)
        return (CGFloat(sums[0]) / scale, CGFloat(sums[1]) / scale, CGFloat(sums[2]) / scale)
    }
}
