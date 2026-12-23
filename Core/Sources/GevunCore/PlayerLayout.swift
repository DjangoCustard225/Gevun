import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// Where the player puts its artwork and controls. Wide screens, and a phone folded partway, get two
/// panes; anything else is one column.
public struct PlayerLayout: Equatable, Sendable {
    public struct Panes: Equatable, Sendable {
        /// Artwork, lyrics or the queue.
        public let content: CGRect
        public let controls: CGRect
    }
    /// Nil when everything goes in one column.
    public let panes: Panes?

    /// - Parameters:
    ///   - safeArea: The part of the player clear of cameras and system bars. Its margins can differ on every side.
    ///   - fold: The screen's fold while it's partly folded, which nothing may lie across.
    public init(safeArea: CGRect, fold: CGRect? = nil) {
        let margin: CGFloat = 12
        let area = safeArea.insetBy(dx: margin, dy: 0)
        if let fold, fold.height > fold.width, fold.minX > area.minX, fold.maxX < area.maxX {
            // Held like a book.
            let panes = Panes(
                content: CGRect(x: area.minX, y: area.minY, width: fold.minX - margin - area.minX, height: area.height),
                controls: CGRect(
                    x: fold.maxX + margin, y: area.minY, width: area.maxX - fold.maxX - margin, height: area.height))
            self.panes = min(panes.content.width, panes.controls.width) >= 240 ? panes : nil
        } else if let fold, fold.width > fold.height, fold.minY > area.minY, fold.maxY < area.maxY {
            // Set down with the lower half flat on a table.
            let panes = Panes(
                content: CGRect(x: area.minX, y: area.minY, width: area.width, height: fold.minY - margin - area.minY),
                controls: CGRect(
                    x: area.minX, y: fold.maxY + margin, width: area.width, height: area.maxY - fold.maxY - margin))
            self.panes = min(panes.content.height, panes.controls.height) >= 240 ? panes : nil
        } else if area.width >= 520, area.width > area.height * 1.15 {
            let gap = 2 * margin
            let width = (area.width - gap) / 2
            panes = Panes(
                content: CGRect(x: area.minX, y: area.minY, width: width, height: area.height),
                controls: CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height))
        } else {
            panes = nil
        }
    }
}
