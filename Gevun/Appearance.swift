import SwiftUI
import GevunCore

struct AppTheme: Equatable {
    let background: Color
    let surface: Color
    let elevated: Color
    let accent: Color
    let secondary: Color
    let border: Color
    let playerPrimary: Color
    let playerSecondary: Color
    let usesOLEDBackground: Bool

    // Native switch thumbs stay light, so their tracks need a darker accent.
    var switchTint: Color { accent.mix(with: .black, by: 0.45) }

    /// The library's pages: black in dark mode and white in light mode. Each colour follows the
    /// colour scheme it's drawn in, so artwork pages and the player can stay dark.
    ///
    /// Made only once: adaptive colours never equal each other, so new ones would redraw every page.
    static let library = AppTheme(
        background: adaptive(dark: .black, light: .white),
        surface: adaptive(dark: UIColor(white: 0.055, alpha: 1), light: UIColor(white: 0.955, alpha: 1)),
        elevated: adaptive(dark: UIColor(white: 0.095, alpha: 1), light: UIColor(white: 0.915, alpha: 1)),
        accent: adaptive(dark: .white, light: .black),
        secondary: adaptive(dark: UIColor(white: 0.67, alpha: 1), light: UIColor(white: 0.44, alpha: 1)),
        border: adaptive(dark: UIColor(white: 1, alpha: 0.08), light: UIColor(white: 0, alpha: 0.1)),
        playerPrimary: Theme.elevated, playerSecondary: Theme.background, usesOLEDBackground: true)

    private static func adaptive(dark: UIColor, light: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? light : dark })
    }

    /// For pages filled with a cover's colour: separators and secondary text are translucent white,
    /// so they stay visible and take on the colour beneath, as in Apple Music.
    var onCoverColor: AppTheme {
        AppTheme(
            background: background, surface: surface, elevated: elevated, accent: accent,
            secondary: .white.opacity(0.6), border: .white.opacity(0.2), playerPrimary: playerPrimary,
            playerSecondary: playerSecondary, usesOLEDBackground: usesOLEDBackground)
    }

    static let fallback = AppTheme(
        background: Theme.background, surface: Theme.surface, elevated: Theme.elevated,
        accent: Theme.defaultAccent, secondary: Theme.secondary, border: Theme.border,
        playerPrimary: Theme.elevated, playerSecondary: Theme.background)

    private static func color(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) -> Color {
        Color(uiColor: UIColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1))
    }

    init(hue: CGFloat, secondaryHue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        usesOLEDBackground = false
        let chroma = saturation < 0.12 ? 0 : min(0.95, max(0.65, saturation * 1.4))
        background = Self.color(hue: hue, saturation: chroma * 0.95, brightness: 0.13)
        surface = Self.color(hue: hue, saturation: chroma * 0.85, brightness: 0.22)
        elevated = Self.color(hue: hue, saturation: chroma * 0.95, brightness: 0.34)
        // The accent is always white; backgrounds and borders still take the artwork's hue.
        accent = Theme.defaultAccent
        secondary = Self.color(hue: hue, saturation: chroma * 0.14, brightness: 0.8)
        border = Self.color(hue: hue, saturation: chroma * 0.55, brightness: 1).opacity(0.13)
        playerPrimary = Self.color(
            hue: hue, saturation: chroma, brightness: chroma == 0 ? 0.38 : min(0.9, max(0.65, brightness)))
        playerSecondary = Self.color(hue: secondaryHue, saturation: chroma, brightness: chroma == 0 ? 0.18 : 0.65)
    }

    /// For an artist's page, coloured from the photo as in Apple Music. Buttons are white, or take on the
    /// colour of the artist's lettering.
    init(page: PageColor, buttons: PageColor?) {
        background = Color(page)
        surface = Color(page.lighter(by: 0.1))
        elevated = Color(page.lighter(by: 0.16))
        accent = buttons.map { Color($0) } ?? .white
        secondary = Color(page.quietText)
        border = .white.opacity(0.16)
        playerPrimary = Theme.elevated
        playerSecondary = Theme.background
        usesOLEDBackground = true
    }

    private init(
        background: Color, surface: Color, elevated: Color, accent: Color, secondary: Color, border: Color,
        playerPrimary: Color, playerSecondary: Color, usesOLEDBackground: Bool = false
    ) {
        self.background = background
        self.surface = surface
        self.elevated = elevated
        self.accent = accent
        self.secondary = secondary
        self.border = border
        self.playerPrimary = playerPrimary
        self.playerSecondary = playerSecondary
        self.usesOLEDBackground = usesOLEDBackground
    }

    init(image: UIImage) {
        guard let pixels = image.pixels(side: 32) else {
            self = .fallback
            return
        }
        var weights = [CGFloat](repeating: 0, count: 12)
        var hues = weights, saturations = weights, brightnesses = weights
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = CGFloat(pixels[offset + 3]) / 255
            guard alpha > 0.5 else { continue }
            let color = UIColor(
                red: CGFloat(pixels[offset]) / 255 / alpha,
                green: CGFloat(pixels[offset + 1]) / 255 / alpha,
                blue: CGFloat(pixels[offset + 2]) / 255 / alpha, alpha: 1)
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
            color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
            guard saturation > 0.12, brightness > 0.12 else { continue }
            let bucket = min(11, Int(hue * 12))
            let weight = saturation * saturation * brightness
            weights[bucket] += weight
            hues[bucket] += hue * weight
            saturations[bucket] += saturation * weight
            brightnesses[bucket] += brightness * weight
        }
        guard let dominant = weights.indices.max(by: { weights[$0] < weights[$1] }), weights[dominant] > 0 else {
            self.init(hue: 0, secondaryHue: 0, saturation: 0, brightness: 0.38)
            return
        }
        let contrasting =
            weights.indices.filter {
                let distance = abs($0 - dominant)
                return min(distance, 12 - distance) >= 3 && weights[$0] > weights[dominant] * 0.08
            }.max(by: { weights[$0] < weights[$1] }) ?? dominant
        self.init(
            hue: hues[dominant] / weights[dominant], secondaryHue: hues[contrasting] / weights[contrasting],
            saturation: saturations[dominant] / weights[dominant],
            brightness: brightnesses[dominant] / weights[dominant])
    }
}

extension UIImage {
    /// The image drawn into a small square, as red, green, blue and alpha bytes, for reading its colours.
    func pixels(side: Int) -> [UInt8]? {
        guard let source = cgImage else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }
}

extension Color {
    fileprivate init(_ color: PageColor) {
        self.init(.sRGB, red: color.red, green: color.green, blue: color.blue)
    }
}

extension EnvironmentValues {
    @Entry var appTheme = AppTheme.fallback
}

/// Everything the player takes from a cover.
private struct CoverLook: Sendable {
    let theme: AppTheme
    let glow: UIImage?
    let tint: UIColor
    let lowerTint: UIColor

    /// Reads every pixel a few times over, so it runs off the main thread and the player keeps moving.
    @concurrent static func reading(_ image: UIImage) async -> CoverLook {
        // The colours come from a small copy, which is much quicker to draw than the cover.
        CoverLook(await image.byPreparingThumbnail(ofSize: CGSize(width: 128, height: 128)) ?? image)
    }

    private init(_ small: UIImage) {
        theme = AppTheme(image: small)
        glow = small.playerGlow()
        tint = glow?.playerTint(over: 1) ?? .white
        lowerTint = glow?.playerTint(over: 0.6) ?? .white
    }
}

@MainActor
@Observable
final class ArtworkAppearance {
    private(set) var theme = AppTheme.fallback
    /// The cover blurred for the player's background, and the tint its quieter text and controls take on.
    private(set) var glow: UIImage?
    private(set) var playerTint = UIColor.white
    /// The same for the bottom of the player, where the background is darker.
    private(set) var playerLowerTint = UIColor.white
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private weak var appliedAPI: NavidromeAPI?
    @ObservationIgnored private var appliedCoverArt: String?

    func update(coverArt: String?, api: NavidromeAPI?, cache: ArtworkCache, reduceMotion: Bool) async {
        let request = UUID()
        revision = request
        guard let coverArt, let api else {
            appliedAPI = nil
            appliedCoverArt = nil
            apply(nil, reduceMotion: reduceMotion)
            return
        }
        // Opening/closing the player must not reapply an identical palette to the native accessory.
        if api === appliedAPI, coverArt == appliedCoverArt { return }
        let image = await cache.image(id: coverArt, api: api, size: 1200)
        let look = if let image { await CoverLook.reading(image) } else { CoverLook?.none }
        guard revision == request, !Task.isCancelled else { return }
        // A cover that didn't load is tried again next time.
        appliedAPI = look == nil ? nil : api
        appliedCoverArt = look == nil ? nil : coverArt
        apply(look, reduceMotion: reduceMotion)
    }

    private func apply(_ look: CoverLook?, reduceMotion: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
            theme = look?.theme ?? .fallback
            glow = look?.glow
            playerTint = look?.tint ?? .white
            playerLowerTint = look?.lowerTint ?? .white
        }
    }
}

struct AppBackground: View {
    @Environment(\.appTheme) private var theme
    var body: some View {
        Group {
            if theme.usesOLEDBackground {
                theme.background
            } else {
                LinearGradient(
                    colors: [theme.elevated, theme.surface, theme.background],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .background(theme.background)
            }
        }.ignoresSafeArea()
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The look chosen in Settings. Gevun started out dark only, so dark is the default.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: Self { self }
    var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .system: "Automatic"
        }
    }
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: .unspecified
        }
    }

    /// Applied to the app's window directly: `preferredColorScheme(nil)` doesn't reliably return to
    /// the system setting after a fixed scheme, and sheets follow their window. The player's window
    /// sits a level above and stays dark.
    @MainActor func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.windowLevel == .normal {
                window.overrideUserInterfaceStyle = interfaceStyle
            }
        }
    }
}
