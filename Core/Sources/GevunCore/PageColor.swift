import Foundation

/// The colour of an artist's page, worked out the way Apple Music does. Channels can lie outside 0 to 1 for
/// colours only wide-gamut screens show.
public struct PageColor: Equatable, Sendable {
    public var red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Six hexadecimal digits, as Apple Music writes colours.
    public init?(hex: String) {
        guard hex.utf8.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(
            red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255
        )
    }

    /// Dark enough for white text. Darker colours stay as they are; lighter ones keep their hue and strength.
    public var page: PageColor {
        let color = perceived
        return color.lightness <= 0.505 ? self : PageColor(lightness: 0.505, a: color.a, b: color.b)
    }

    /// Light enough for buttons on a page. A pale colour is already.
    public var button: PageColor {
        let color = perceived
        guard color.lightness < 0.84 else { return self }
        // Very strong colours don't exist this light.
        let strength = min(1, 0.13 / max(0.001, hypot(color.a, color.b)))
        return PageColor(lightness: 0.84, a: color.a * strength, b: color.b * strength)
    }

    /// Mixed with white.
    public func lighter(by share: Double) -> PageColor {
        PageColor(
            red: red + (1 - red) * share, green: green + (1 - green) * share, blue: blue + (1 - blue) * share)
    }

    /// Quieter text on this colour, which adds the same light to any page.
    public var quietText: PageColor {
        PageColor(red: min(1, red + 0.58), green: min(1, green + 0.58), blue: min(1, blue + 0.6))
    }

    /// The colour in Oklab, where equal steps look equally large.
    private var perceived: (lightness: Double, a: Double, b: Double) {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let r = linear(red), g = linear(green), b = linear(blue)
        let long = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let medium = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let short = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (
            0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short,
            1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short,
            0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short
        )
    }

    private init(lightness: Double, a: Double, b: Double) {
        let long = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let medium = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let short = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        func encoded(_ value: Double) -> Double {
            let size = abs(value)
            let result = size <= 0.0031308 ? 12.92 * size : 1.055 * pow(size, 1 / 2.4) - 0.055
            return value < 0 ? -result : min(1, result)
        }
        self.init(
            red: encoded(4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short),
            green: encoded(-1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short),
            blue: encoded(-0.0041960863 * long - 0.7034186147 * medium + 1.7076147010 * short))
    }
}
