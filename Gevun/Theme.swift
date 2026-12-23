import SwiftUI
import GevunCore

enum Theme {
    static let background = Color(red: 0.035, green: 0.045, blue: 0.05)
    static let surface = Color(red: 0.075, green: 0.09, blue: 0.10)
    static let elevated = Color(red: 0.115, green: 0.13, blue: 0.14)
    static let defaultAccent = Color.white
    static let secondary = Color(red: 0.59, green: 0.65, blue: 0.63)
    static let border = Color.white.opacity(0.08)
    static let artworkCornerRadius: CGFloat = 3
    static let playerArtworkCornerRadius: CGFloat = 8
}

extension View {
    func pageBackground() -> some View {
        modifier(PageBackground())
    }

    func readingWidth() -> some View { frame(maxWidth: 1000).frame(maxWidth: .infinity) }

    /// Standard margins for the content of a scrolling page, plus the status-bar tap that scrolls it to the top.
    func scrollPageContent(vertical: CGFloat = 12) -> some View {
        padding(.horizontal, 16).padding(.vertical, vertical).frame(maxWidth: .infinity)
            .background { NativeScrollToTop().frame(width: 0, height: 0) }
    }
}

/// A hairline between list rows, indented to line up with the row's text.
struct RowDivider: View {
    @Environment(\.appTheme) private var theme
    var inset: CGFloat = 0
    var body: some View { Divider().overlay(theme.border).padding(.leading, inset) }
}

private struct PageBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.background(AppBackground()).scrollContentBackground(.hidden).scrollEdgeEffectStyle(.soft, for: .all)
            .scrollIndicators(.hidden)
            .toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar)
            // Bars still shrink on scroll, but the page's insets stay put. Otherwise a swipe back that starts
            // with shrunk bars loops forever (iOS 27): new insets move the scroll offset, which resizes the bars.
            .toolbarMinimizationSafeAreaAdjustment(.disabled, for: .navigationBar)
            .toolbarMinimizationSafeAreaAdjustment(.disabled, for: .tabBar)
    }
}

/// The app icon artwork, shown in About Gevun.
struct BrandMark: View {
    var size: CGFloat = 64
    var body: some View {
        Image("BrandMark").resizable().interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}
