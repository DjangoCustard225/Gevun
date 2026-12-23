import SwiftUI

/// The top of an album, playlist or artist page on a wide screen: the cover beside its heading and
/// play buttons. Falls back to `compact` when the page is too narrow, as beside a sidebar.
struct CollectionHeader<Cover: View, Details: View, Compact: View>: View {
    @Environment(\.wideLayout) private var wide
    @Environment(\.verticalSizeClass) private var height
    @ViewBuilder var cover: Cover
    /// The heading and play buttons, given the alignment to lay them out with.
    @ViewBuilder var details: (HorizontalAlignment) -> Details
    /// The cover above centred details.
    @ViewBuilder var compact: Compact

    var body: some View {
        // A phone on its side has little height, so the play buttons need a smaller cover to stay in view.
        let short = height == .compact
        let side: CGFloat = short ? 176 : 260
        if wide {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: short ? .center : .bottom, spacing: short ? 24 : 32) {
                    cover.frame(width: side, height: side)
                    VStack(alignment: .leading, spacing: short ? 14 : 20) { details(.leading) }
                        .frame(minWidth: 292, idealWidth: 292, maxWidth: .infinity, alignment: .leading)
                }
                // Clears the navigation bar's buttons.
                .padding(.horizontal, 20).padding(.top, short ? 56 : 104).padding(.bottom, 14)
                stacked
            }
        } else {
            stacked
        }
    }

    private var stacked: some View {
        VStack(spacing: 0) {
            compact
            VStack(spacing: 16) { details(.center) }.padding(.horizontal, 20).padding(.top, 10)
        }
    }
}

extension View {
    /// Styles a page's title, larger beside the cover than below it.
    func collectionTitle(_ alignment: HorizontalAlignment) -> some View {
        font(alignment == .leading ? .largeTitle.weight(.bold) : .title2.weight(.bold)).foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    /// Lines a page's heading up with its play buttons.
    func collectionHeading(_ alignment: HorizontalAlignment) -> some View {
        multilineTextAlignment(alignment == .leading ? .leading : .center)
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }
}
