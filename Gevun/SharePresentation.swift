import SwiftUI
import UIKit
import Observation
import GevunCore

/// Menu actions send share requests to the screen that stays mounted after the menu closes.
@MainActor
@Observable
final class SharePresenter {
    enum Request: Identifiable {
        /// A listening link the server creates for songs, albums or playlists.
        case listeningLink(id: UUID = UUID(), ids: [String])
        /// Downloaded songs, sent as audio files.
        case export(id: UUID = UUID(), copies: [OfflineSong])

        var id: UUID {
            switch self {
            case .listeningLink(let id, _), .export(let id, _): id
            }
        }
    }
    var request: Request?
}

extension View {
    /// Presents listening links and download exports asked for by menus inside this view.
    func sharePresentation() -> some View { modifier(SharePresentation()) }
}

private struct SharePresentation: ViewModifier {
    @Environment(AppStore.self) private var store
    @State private var presenter = SharePresenter()

    func body(content: Content) -> some View {
        content
            .environment(presenter)
            .sheet(item: $presenter.request) { request in
                switch request {
                case .listeningLink(_, let ids): ListeningLinkView(ids: ids)
                case .export(_, let copies): DownloadExportView(copies: copies)
                }
            }
            .onChange(of: store.sessionID) { _, _ in presenter.request = nil }
    }
}

struct ServerShareButton: View {
    @Environment(SharePresenter.self) private var presenter
    let ids: [String]
    var body: some View {
        Button("Share listening link", systemImage: "square.and.arrow.up") {
            presenter.request = .listeningLink(ids: ids)
        }.disabled(ids.isEmpty)
    }
}

private struct ListeningLinkView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let ids: [String]
    @State private var url: URL?
    @State private var message: String?
    @State private var attempt = 0

    var body: some View {
        // A ZStack, not a Group: a Group would restart the task below when the share sheet replaces
        // the progress, and create a second link.
        ZStack {
            if let url {
                ActivitySheet(items: [url]) { _ in dismiss() }.ignoresSafeArea()
            } else {
                NavigationStack {
                    VStack(spacing: 16) {
                        if let message {
                            ContentUnavailableView {
                                Label("Couldn't create link", systemImage: "link")
                            } description: {
                                Text(message)
                            } actions: {
                                Button("Try again") { attempt += 1 }
                            }
                        } else {
                            ProgressView("Creating listening link")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    }
                }
            }
        }
        .task(id: attempt) {
            guard let api = store.api else {
                message = "Connect to your server to create a link."
                return
            }
            message = nil
            do {
                let value = try await api.share(ids)
                guard !Task.isCancelled, store.api === api else { return }
                url = value
            } catch {
                if !Task.isCancelled { message = friendlyError(error) }
            }
        }
    }
}

/// The system share sheet for `items`. `onComplete` gets the chosen activity, or nil when it was dismissed.
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    let onComplete: (UIActivity.ActivityType?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { activity, completed, _, _ in
            Task { @MainActor in onComplete(completed ? activity : nil) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
