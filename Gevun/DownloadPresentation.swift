import SwiftUI
import GevunCore

struct DownloadSelection: Identifiable {
    let id = UUID()
    let songs: [Song]
    let album: Album?
    let instance: Instance
}

extension View {
    func downloadPresentation(fromPlayer: Bool = false) -> some View {
        modifier(DownloadPresentation(fromPlayer: fromPlayer))
    }
}

private struct DownloadPresentation: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    let fromPlayer: Bool
    func body(content: Content) -> some View {
        // Read here, not only inside the binding, so this view is sure to update when the player opens or closes.
        let active = interface.expanded == fromPlayer
        return content.sheet(
            item: Binding(
                get: { active ? store.downloadSelection : nil },
                set: { store.downloadSelection = $0 }
            )
        ) { selection in
            DownloadOptionsView(selection: selection).environment(store)
        }
    }
}
