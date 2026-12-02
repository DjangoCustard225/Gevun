import SwiftUI
import UIKit
import GevunCore

/// "Export" for downloaded songs. The files are prepared in a sheet with progress, then shared.
struct DownloadExportButton: View {
    @Environment(SharePresenter.self) private var presenter
    let copies: [OfflineSong]
    var title: LocalizedStringKey = "Export download"

    var body: some View {
        Button(title, systemImage: "square.and.arrow.up") {
            presenter.request = .export(copies: copies)
        }
        .disabled(copies.isEmpty)
    }
}

/// Writes tagged copies of downloaded songs a few at a time, showing how far it has got, then opens
/// the share sheet with all of them. Cancelling or closing the sheet stops the work and deletes the copies.
struct DownloadExportView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let copies: [OfflineSong]
    @State private var finished = 0
    @State private var files: [URL]?
    @State private var message: String?
    @State private var directory: URL?
    /// Set when the files went somewhere that may still be reading them after the sheet closes.
    @State private var keepFiles = false

    var body: some View {
        // A ZStack, not a Group, so the task and cleanup below belong to the sheet rather than to each
        // branch: swapping the progress for the share sheet must not prepare again or delete the files.
        ZStack {
            if let files {
                ActivitySheet(items: files) { activity in
                    // AirDrop can still be sending after it reports back; the folder is removed later instead.
                    keepFiles = activity == .airDrop
                    dismiss()
                }
                .ignoresSafeArea()
            } else {
                NavigationStack {
                    progress
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 32)
                        .navigationTitle(copies.count == 1 ? "Export Song" : "Export Songs")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                        }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await prepare() }
        .onDisappear {
            guard !keepFiles, let directory else { return }
            Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: directory) }
        }
    }

    @ViewBuilder private var progress: some View {
        if let message {
            ContentUnavailableView(
                "Couldn't export", systemImage: "exclamationmark.triangle", description: Text(message))
        } else if copies.count == 1 {
            ProgressView("Preparing \(copies[0].song.title)…")
        } else {
            VStack(spacing: 12) {
                ProgressView(value: Double(finished), total: Double(copies.count))
                Text("Preparing \(finished) of \(copies.count) songs")
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(finished)))
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func prepare() async {
        let names = DownloadExportNames.filenames(for: copies)
        let items = Array(zip(store.downloads.exportSources(for: copies), names))
            .map { (source: $0.0, filename: $0.1) }
        // A single song may ask the server for tags it's missing. Larger exports use only what each
        // download saved, so they never wait on the network.
        let api: NavidromeAPI? =
            copies.count == 1 && store.downloads.connected
            ? store.downloads.instance(namespace: copies[0].key.namespace).map(DownloadAudioExport.makeAPI) : nil
        // Tagged copies are full files, so a large export could otherwise fill the device.
        let needed = copies.filter(DownloadAudioExport.rewrites).reduce(Int64(0)) { $0 + $1.bytes }
        let reserve: Int64 = 250 * 1024 * 1024
        if needed > 0, let available = DownloadAudioExport.availableSpace(), needed + reserve > available {
            let size = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
            message =
                "Exporting these songs needs about \(size(needed)) of free space, and \(size(max(0, available))) is available. Free up space, or export fewer songs at a time."
            return
        }
        // Keeps preparing for a while if the app goes to the background.
        let background = BackgroundActivity(name: "Export songs")
        defer { background.end() }
        do {
            let folder = try await Task.detached(priority: .userInitiated) {
                try DownloadAudioExport.makeSessionDirectory()
            }.value
            directory = folder
            let prepared = try await DownloadAudioExport.prepareAll(items, in: folder, api: api) { count in
                finished = count
            }
            guard !Task.isCancelled else { return }
            if prepared.isEmpty {
                message = "The downloaded files couldn't be read. Try downloading them again."
            } else {
                files = prepared
            }
        } catch {
            if !Task.isCancelled { message = friendlyDownloadError(error) }
        }
    }
}
