import SwiftUI

struct PlayerBackdrop: View {
    @Environment(ArtworkAppearance.self) private var appearance
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The cover, blurred once into a small image. A live blur would be redrawn on every frame of the
    /// player's animations.
    @State private var glow: UIImage?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(
                    colors: [theme.playerPrimary, theme.playerSecondary, theme.playerPrimary], startPoint: .topLeading,
                    endPoint: .bottomTrailing)
                if let glow {
                    Image(uiImage: glow).resizable().interpolation(.high).scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height).opacity(0.55)
                        .id(ObjectIdentifier(glow)).transition(.opacity)
                }
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.12), location: 0),
                        .init(color: .black.opacity(0.35), location: 0.5),
                        .init(color: .black.opacity(0.72), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }.allowsHitTesting(false).accessibilityHidden(true)
            .task(id: appearance.image.map(ObjectIdentifier.init)) {
                let image = appearance.image
                let blurred = await Task.detached(priority: .userInitiated) { image.flatMap(Self.blurred) }.value
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion || glow == nil ? nil : .easeInOut(duration: 0.45)) { glow = blurred }
            }
    }

    nonisolated private static func blurred(_ image: UIImage) -> UIImage? {
        let side: CGFloat = 128
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        guard let input = CIImage(image: small) else { return nil }
        let output = input.clampedToExtent()
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.8])
            .applyingGaussianBlur(sigma: 10).cropped(to: input.extent)
        return CIContext().createCGImage(output, from: output.extent).map { UIImage(cgImage: $0) }
    }
}

/// The player's background on iPad and iPhone Duo's inner screen: one deep shade of the cover, so a
/// large screen stays calm around the artwork.
struct QuietPlayerBackdrop: View {
    @Environment(ArtworkAppearance.self) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var color = Color(white: 0.12)

    var body: some View {
        color.saturation(0.55)
            .overlay {
                LinearGradient(
                    colors: [.black.opacity(0.1), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: appearance.image, initial: true) { old, image in
                let shade = image.flatMap(CoverColor.page) ?? Color(white: 0.12)
                withAnimation(reduceMotion || old == image ? nil : .easeInOut(duration: 0.5)) { color = shade }
            }
    }
}
