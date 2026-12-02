import Foundation
import UIKit
import GevunCore

struct DownloadExportSource: Sendable {
    let copy: OfflineSong
    let url: URL
    let album: Album?
    let artworkURL: URL?
    let lyricsURL: URL
}

/// Writes shareable copies of downloaded songs, named "Artist - Title", with the library's tags added.
enum DownloadAudioExport {
    /// Prepares every song in `items` inside `directory`, a few at a time, calling `progress` with the
    /// number finished so far. Songs that can't be read are left out; the rest keep their order.
    static func prepareAll(
        _ items: [(source: DownloadExportSource, filename: String)], in directory: URL, api: NavidromeAPI?,
        progress: @escaping @MainActor @Sendable (Int) -> Void
    ) async throws -> [URL] {
        var results = [URL?](repeating: nil, count: items.count)
        // Enough to overlap file reads with tagging, without many large files in flight at once.
        let width = min(3, items.count)
        try await withThrowingTaskGroup(of: (Int, URL?).self) { group in
            var next = 0
            var finished = 0
            while next < width {
                let index = next
                group.addTask {
                    (
                        index,
                        try? await prepare(
                            items[index].source, filename: items[index].filename, in: directory, api: api)
                    )
                }
                next += 1
            }
            while let (index, url) = try await group.next() {
                try Task.checkCancellation()
                results[index] = url
                finished += 1
                await progress(finished)
                if next < items.count {
                    let index = next
                    group.addTask {
                        (
                            index,
                            try? await prepare(
                                items[index].source, filename: items[index].filename, in: directory, api: api)
                        )
                    }
                    next += 1
                }
            }
        }
        try Task.checkCancellation()
        return results.compactMap { $0 }
    }

    /// Writes a tagged copy of one song. When tags can't be added, the file is copied as it is, so a
    /// song is never left out of an export just because its metadata is unusual.
    static func prepare(_ source: DownloadExportSource, filename: String, in directory: URL, api: NavidromeAPI?)
        async throws -> URL
    {
        try Task.checkCancellation()
        guard try source.url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let format = source.copy.quality.format
        let isFLAC = format == .original && source.url.pathExtension.lowercased() == "flac"
        if rewrites(source.copy) {
            let destination = directory.appendingPathComponent(filename)
            do {
                let metadata = await loadMetadata(for: source, api: api)
                try Task.checkCancellation()
                if isFLAC {
                    try await TaggedFLACExport.write(from: source.url, to: destination, metadata: metadata)
                } else if format == .mp3 {
                    try await TaggedMP3Export.write(from: source.url, to: destination, metadata: metadata)
                } else {
                    try await TaggedAACExport.write(from: source.url, to: destination, metadata: metadata)
                }
                return destination
            } catch {
                try? FileManager.default.removeItem(at: destination)
                try Task.checkCancellation()
            }
        }
        // Untagged formats, and files that couldn't be tagged, keep their own container and extension.
        let stem = (filename as NSString).deletingPathExtension
        let destination = available(
            directory.appendingPathComponent(stem).appendingPathExtension(source.url.pathExtension))
        // On the device's file system this is a clone: instant, and it takes no extra space.
        try FileManager.default.copyItem(at: source.url, to: destination)
        return destination
    }

    /// Whether exporting `copy` writes a new file with tags added. Other formats are cloned, which
    /// takes no extra space.
    static func rewrites(_ copy: OfflineSong) -> Bool {
        switch copy.quality.format {
        case .aac, .mp3: true
        case .original: URL(fileURLWithPath: copy.filename).pathExtension.lowercased() == "flac"
        case .opus: false
        }
    }

    /// Free space on the volume that holds export copies, if the system reports it.
    static func availableSpace() -> Int64? {
        try? root.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    /// A folder for one export. Folders left by earlier exports are removed after an hour, by which
    /// time anything they were shared with has finished reading them.
    static func makeSessionDirectory() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        removeSessions(olderThan: 3600)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return directory
    }

    /// Deletes export folders older than `age` seconds, or all of them when `age` is zero.
    static func removeSessions(olderThan age: TimeInterval) {
        let expiry = Date().addingTimeInterval(-age)
        let folders =
            (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey]))
            ?? []
        for folder in folders {
            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            if age <= 0 || created < expiry { try? FileManager.default.removeItem(at: folder) }
        }
    }

    /// An API with short timeouts, for filling in tags a single export is missing.
    static func makeAPI(for instance: Instance) -> NavidromeAPI {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: SameOriginRedirects(), delegateQueue: nil)
        return NavidromeAPI(instance: instance, session: session)
    }

    private static let root = FileManager.default.temporaryDirectory.appendingPathComponent(
        "GevunExports", isDirectory: true)

    /// `url`, or "name (2).ext" and so on when that name is already taken.
    private static func available(_ url: URL) -> URL {
        var candidate = url
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let stem = url.deletingPathExtension().lastPathComponent
            candidate = url.deletingLastPathComponent().appendingPathComponent("\(stem) (\(number))")
                .appendingPathExtension(url.pathExtension)
            number += 1
        }
        return candidate
    }

    /// Tags from what the download saved on the device, asking the server only for missing pieces
    /// and only when `api` is given.
    private static func loadMetadata(for source: DownloadExportSource, api: NavidromeAPI?) async
        -> DownloadExportMetadata
    {
        let album: Album?
        if let cached = source.album {
            album = cached
        } else if let id = source.copy.song.albumId, let api {
            album = try? await api.album(id)
        } else {
            album = nil
        }
        async let lyrics = lyrics(for: source, api: api)
        async let artwork = artwork(for: source, album: album, api: api)
        return await DownloadExportMetadata(song: source.copy.song, album: album, lyrics: lyrics, artwork: artwork)
    }

    private static func lyrics(for source: DownloadExportSource, api: NavidromeAPI?) async -> [StructuredLyrics] {
        // A saved file is the server's answer, even when it's empty because the song has no lyrics.
        if let data = try? Data(contentsOf: source.lyricsURL),
            let cached = try? JSONDecoder().decode([StructuredLyrics].self, from: data)
        {
            return cached
        }
        guard !Task.isCancelled, let api else { return [] }
        return (try? await api.lyrics(for: source.copy.song)) ?? []
    }

    private static func artwork(for source: DownloadExportSource, album: Album?, api: NavidromeAPI?) async -> Data? {
        var data = source.artworkURL.flatMap { try? Data(contentsOf: $0) }
        if data == nil, !Task.isCancelled, let id = source.copy.song.coverArt ?? album?.coverArt, let api {
            data = try? await api.artwork(id, size: 1200)
        }
        guard let data else { return nil }
        // PNG and JPEG go in as they are; anything else is converted, since tags only carry those two.
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) || data.starts(with: [0xFF, 0xD8, 0xFF]) { return data }
        return UIImage(data: data)?.jpegData(compressionQuality: 0.95)
    }
}
