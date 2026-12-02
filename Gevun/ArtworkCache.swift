import UIKit
import GevunCore

/// Cover images, from memory first, then this device (downloads and an on-disk cache), then the server.
@MainActor
final class ArtworkCache {
    weak var downloads: DownloadStore?
    private let cache = NSCache<NSString, UIImage>()
    private let disk = ArtworkDiskCache()
    /// Covers being fetched, with a token for each caller still waiting. A fetch nobody is waiting for
    /// any more, such as for a row scrolled off screen, is cancelled so visible covers load first.
    private var loads: [String: (task: Task<UIImage?, Never>, waiters: Set<UUID>)] = [:]
    /// Covers the server couldn't provide, so scrolling past them doesn't ask again straight away.
    private var failures: [String: Date] = [:]
    private var generation = UUID()
    private static let retryDelay: TimeInterval = 300

    init() {
        cache.totalCostLimit = 60 * 1024 * 1024
        cache.countLimit = 180
        Task.detached(priority: .background) { [disk] in await disk.trim() }
    }

    func cachedImage(id: String, api: NavidromeAPI, size: Int) -> UIImage? {
        cache.object(forKey: key(id: id, api: api, size: size) as NSString)
    }

    func image(id: String, api: NavidromeAPI, size: Int = 600) async -> UIImage? {
        let key = key(id: id, api: api, size: size)
        if let image = cache.object(forKey: key as NSString) { return image }
        let generation = generation
        // Offline, the server isn't tried at all, and a miss isn't remembered, so covers load once it's back.
        let online = downloads?.connected ?? true
        let task: Task<UIImage?, Never>
        if let load = loads[key] {
            task = load.task
        } else {
            if let failed = failures[key], Date().timeIntervalSince(failed) < Self.retryDelay { return nil }
            task = load(id: id, key: key, api: api, size: size, online: online)
            loads[key] = (task, [])
        }
        let token = UUID()
        loads[key]?.waiters.insert(token)
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.release(token, key: key, task: task) }
        }
        // Checked before releasing: the last caller to release cancels the finished task.
        let usable = self.generation == generation && !task.isCancelled && !Task.isCancelled
        release(token, key: key, task: task)
        guard usable else { return nil }
        if let result {
            failures[key] = nil
            let cost =
                result.cgImage.map { $0.bytesPerRow * $0.height } ?? Int(result.size.width * result.size.height * 4)
            cache.setObject(result, forKey: key as NSString, cost: cost)
        } else if online {
            failures[key] = Date()
        }
        return result
    }

    private func load(id: String, key: String, api: NavidromeAPI, size: Int, online: Bool) -> Task<UIImage?, Never> {
        let local = downloads?.artworkURL(id, instance: api.instance)
        let disk = disk
        return Task<UIImage?, Never> {
            // Files are read off the main thread, several at once.
            var data = await local.asyncFlatMap { await disk.read($0) }
            var fetched = false
            if data == nil { data = await disk.data(for: key) }
            if data == nil, online, !Task.isCancelled {
                data = try? await api.artwork(id, size: size)
                fetched = data != nil
            }
            guard let data, !Task.isCancelled, let source = UIImage(data: data) else { return nil }
            if fetched { await disk.store(data, for: key) }
            // UIKit decodes and downsamples asynchronously before the image reaches a frame.
            // Bound the decoded size even when a server ignores the requested thumbnail size.
            let prepared = await source.byPreparingThumbnail(ofSize: CGSize(width: size, height: size))
            guard !Task.isCancelled else { return nil }
            return prepared ?? source
        }
    }

    /// Stops waiting for a fetch. Calling it twice for one caller does nothing more.
    private func release(_ token: UUID, key: String, task: Task<UIImage?, Never>) {
        guard var load = loads[key], load.task == task else { return }
        load.waiters.remove(token)
        if load.waiters.isEmpty {
            // Finished fetches are cached by now; unfinished ones nobody wants are stopped.
            task.cancel()
            loads[key] = nil
        } else {
            loads[key] = load
        }
    }

    private func key(id: String, api: NavidromeAPI, size: Int) -> String {
        "\(api.instance.id):\(id):\(size)"
    }

    /// Forgets covers held in memory, such as when switching servers. The disk cache is keyed by server and stays.
    func clear() {
        generation = UUID()
        loads.values.forEach { $0.task.cancel() }
        loads.removeAll()
        failures.removeAll()
        cache.removeAllObjects()
    }
}

/// Covers kept between launches so lists don't download them again. Least recently used files go first.
///
/// Each cover is its own file and writes are atomic, so reads and writes run side by side off the main
/// thread rather than queueing behind each other: a screenful of covers loads at once.
final class ArtworkDiskCache: Sendable {
    private let directory: URL
    private let limit: Int64 = 200 * 1024 * 1024

    init() {
        directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    @concurrent func read(_ url: URL) async -> Data? { try? Data(contentsOf: url) }

    @concurrent func data(for key: String) async -> Data? {
        let url = file(for: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        // Marks the file as recently used for trimming.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    @concurrent func store(_ data: Data, for key: String) async {
        try? data.write(to: file(for: key), options: .atomic)
    }

    /// Deletes the least recently used covers once the cache passes its limit. It looks at every
    /// file, so it waits until launch is over and runs at the lowest priority.
    @concurrent func trim() async {
        try? await Task.sleep(for: .seconds(15))
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: keys)
        else { return }
        var entries = files.compactMap { url -> (url: URL, size: Int64, used: Date)? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > limit else { return }
        entries.sort { $0.used < $1.used }
        for entry in entries where total > limit * 4 / 5 {
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    private func file(for key: String) -> URL {
        directory.appendingPathComponent(SubsonicToken.hash(password: key, salt: ""))
    }
}

extension Optional {
    fileprivate func asyncFlatMap<Result>(_ transform: (Wrapped) async -> Result?) async -> Result? {
        guard let value = self else { return nil }
        return await transform(value)
    }
}
