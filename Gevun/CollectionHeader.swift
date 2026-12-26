import SwiftUI

/// The top of an album, playlist or artist page on a wide screen: the cover beside its heading and
/// play buttons. Falls back to `compact` when the page is too narrow, as beside a sidebar.
struct CollectionHeader<Cover: View, Details: View, Compact: View>: View {
    @Environment(\.wideLayout) private var wide
    @Environment(\.roomyLayout) private var roomy
    @Environment(\.pageMargin) private var margin
    /// Whether the cover always goes above the details.
    var stacks = false
    /// How far the centred details reach up over the cover.
    var overlap: CGFloat = 0
    @ViewBuilder var cover: Cover
    /// The heading and play buttons, given the alignment to lay them out with.
    @ViewBuilder var details: (HorizontalAlignment) -> Details
    /// The cover above centred details.
    @ViewBuilder var compact: Compact

    var body: some View {
        // A phone on its side has little height, so the play buttons need a smaller cover to stay in view.
        let side: CGFloat = roomy ? 300 : 176
        if wide, !stacks {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: roomy ? .bottom : .center, spacing: roomy ? 34 : 24) {
                    cover.frame(width: side, height: side)
                    VStack(alignment: .leading, spacing: roomy ? 24 : 14) { details(.leading) }
                        .frame(minWidth: 292, idealWidth: 292, maxWidth: .infinity, alignment: .leading)
                }
                // Clears the navigation bar's buttons.
                .padding(.horizontal, margin).padding(.top, roomy ? 100 : 56).padding(.bottom, roomy ? 16 : 14)
                stacked
            }
        } else {
            stacked
        }
    }

    private var stacked: some View {
        VStack(spacing: 0) {
            compact
            VStack(spacing: 16) { details(.center) }.padding(.horizontal, 20).padding(.top, 10 - overlap)
        }
    }
}

extension View {
    /// Styles a page's title.
    func collectionTitle() -> some View {
        font(.title2.weight(.bold)).foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    /// Lines a page's heading up with its play buttons.
    func collectionHeading(_ alignment: HorizontalAlignment) -> some View {
        multilineTextAlignment(alignment == .leading ? .leading : .center)
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }
}
