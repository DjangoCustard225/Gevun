import Foundation
import GevunCore
import Network
import Observation

@MainActor
@Observable
final class DownloadStore {
    /// The index as saved to `library.json`. Views observe `jobs`, `savedCopies` and `savedAlbums`
    /// instead, so a transfer changing state doesn't redraw or re-sort pages that only list saved songs.
    @ObservationIgnored private var library = DownloadLibrary() {
        didSet { publish() }
    }
    private(set) var jobs: [DownloadJob] = []
    private(set) var savedCopies: [OfflineSong] = []
    private(set) var savedAlbums: [OfflineAlbum] = []
    private(set) var savedKeys: Set<DownloadKey> = []
    private(set) var progress: [UUID: Double] = [:]
    private(set) var connected = false
    private(set) var onWiFi = false
    private(set) var storageError: String?
    var wifiOnly: Bool {
        didSet {
            guard wifiOnly != oldValue else { return }
            UserDefaults.standard.set(wifiOnly, forKey: PreferenceKey.downloadsWiFiOnly)
            // Each request captures the cellular policy. Recreate unfinished requests when it changes.
            restart(Array(active.keys))
            pump()
        }
    }
    @ObservationIgnored private var instances: [String: Instance] = [:]
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let delegate: DownloadDelegate
    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var active: [UUID: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var validations: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var metadataTask: Task<Void, Never>?
    /// The index as last saved, restored if a later save fails.
    @ObservationIgnored private var committedLibrary = DownloadLibrary()
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var unsaved = false
    @ObservationIgnored private var afterSave: [() -> Void] = []
    @ObservationIgnored private var reconciling = true
    @ObservationIgnored private var configurationRevision = UUID()
    @ObservationIgnored private var backgroundEventsFinished = false
    @ObservationIgnored private var backgroundCompletion: (() -> Void)?
    /// Sorted lists per server, kept until the library changes, so pages don't re-sort on every redraw.
    @ObservationIgnored private var sortedCopies: [String: [OfflineSong]] = [:]
    @ObservationIgnored private var sortedAlbums: [String: [Album]] = [:]
    @ObservationIgnored private var sorting: Task<Void, Never>?
    /// Saved songs by key, rebuilt after the library changes, since playback looks them up often.
    @ObservationIgnored private var copyIndex: [DownloadKey: OfflineSong]?
    /// Songs whose cover, album and lyrics were already fetched (or tried) while this connection lasted.
    @ObservationIgnored private var metadataChecked: Set<DownloadKey> = []
    /// False until `library.json` has been read, off the main thread, at launch.
    @ObservationIgnored private var loaded = false
    /// Changes and transfer events that arrived before the index was read, run once it has been.
    @ObservationIgnored private var waitingForLoad: [() -> Void] = []

    static let sessionIdentifier = "app.gevun.music.downloads"

    init() {
        wifiOnly = UserDefaults.standard.object(forKey: PreferenceKey.downloadsWiFiOnly) as? Bool ?? true
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OfflineMusic", isDirectory: true)
        delegate = DownloadDelegate(root: root)
        delegate.owner = self
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 2
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 7 * 24 * 3600
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let reconnected = !self.connected && path.status == .satisfied
                // Anything that failed while the connection was poor gets one more try.
                if reconnected { self.metadataChecked = [] }
                self.connected = path.status == .satisfied
                self.onWiFi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
                if !self.canTransfer { self.metadataTask?.cancel() }
                self.resumeWaiting()
                self.pump()
                self.cacheMetadata()
            }
        }
        monitor.start(queue: DispatchQueue(label: "app.gevun.download-network"))
        // A large index takes a moment to read, so launch doesn't wait for it.
        Task { [weak self, root] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try Self.readLibrary(root: root) }
            }.value
            self?.finishLoading(result)
        }
    }

    /// Reads the saved index and drops songs whose files are gone.
    private nonisolated static func readLibrary(root: URL) throws -> DownloadLibrary {
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var directory = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        var library = try readIndex(root: root)
        // One look at the folder rather than one file check per saved song.
        let present = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
        library.copies.removeAll { !present.contains($0.filename) }
        return library
    }

    /// The saved index, or an empty one before anything has been downloaded.
    private nonisolated static func readIndex(root: URL) throws -> DownloadLibrary {
        let index = root.appendingPathComponent("library.json")
        guard FileManager.default.fileExists(atPath: index.path) else { return DownloadLibrary() }
        return try JSONDecoder().decode(DownloadLibrary.self, from: Data(contentsOf: index))
    }

    private func finishLoading(_ result: Result<DownloadLibrary, any Error>) {
        switch result {
        case .success(let saved):
            library = saved
            committedLibrary = saved
        case .failure(let error):
            storageError = "Couldn't open download storage. \(error.localizedDescription)"
        }
        loaded = true
        let waiting = waitingForLoad
        waitingForLoad = []
        for action in waiting { action() }
    }

    /// Returns once the saved index has been read, for work that compares against saved songs.
    func ready() async {
        guard !loaded else { return }
        await withCheckedContinuation { continuation in
            waitingForLoad.append { continuation.resume() }
        }
    }

    /// Before the index has been read, keeps `action` for afterwards and returns true, so the caller
    /// stops there instead of working on an empty index.
    private func deferUntilLoaded(_ action: @escaping @MainActor (DownloadStore) -> Void) -> Bool {
        guard !loaded else { return false }
        waitingForLoad.append { [weak self] in
            if let self { action(self) }
        }
        return true
    }

    var canTransfer: Bool { connected && (!wifiOnly || onWiFi) }
    var waitingMessage: String? {
        if !connected { return "Waiting for a connection" }
        return wifiOnly && !onWiFi ? "Waiting for Wi-Fi" : nil
    }

    func configure(instances: [Instance]) {
        if deferUntilLoaded({ $0.configure(instances: instances) }) { return }
        reconciling = true
        let revision = UUID()
        configurationRevision = revision
        let previous = self.instances
        self.instances = Dictionary(uniqueKeysWithValues: instances.map { (DownloadKey.namespace(for: $0), $0) })
        // Transfers signed with a changed password start again with the new one.
        let changed = Set(
            previous.compactMap { namespace, old in
                self.instances[namespace].map { $0.password != old.password } == true ? namespace : nil
            })
        restart(library.jobs.filter { active[$0.id] != nil && changed.contains($0.key.namespace) }.map(\.id))
        session.getAllTasks { [weak self] tasks in
            Task { @MainActor in
                guard let self, self.configurationRevision == revision else { return }
                let live = self.instances
                let removed = Set(self.library.jobs.map(\.key.namespace) + self.library.copies.map(\.key.namespace))
                    .subtracting(live.keys)
                for namespace in removed { self.removeNamespace(namespace) }
                self.active = [:]
                let ids = Set(self.library.jobs.map(\.id))
                for task in tasks {
                    guard let download = task as? URLSessionDownloadTask,
                        let text = task.taskDescription, let id = UUID(uuidString: text),
                        ids.contains(id), self.validations[id] == nil
                    else { task.cancel(); continue }
                    self.active[id] = download
                }
                // Changes are made to a copy and applied once, rather than once per job.
                let staged = self.stagedFiles()
                var jobs = self.library.jobs
                var finished: [(id: UUID, file: URL)] = []
                for index in jobs.indices where self.validations[jobs[index].id] == nil {
                    let job = jobs[index]
                    if let file = staged[job.id] {
                        finished.append((job.id, file))
                    } else if self.active[job.id] == nil && job.state != .failed {
                        jobs[index].state = .queued
                    }
                }
                self.library.jobs = jobs
                for (id, file) in finished { self.validate(id, file: file) }
                self.reconciling = false
                self.persist()
                self.pruneUnreferencedFiles()
                self.pump()
                self.cacheMetadata()
                self.finishBackgroundEventsIfReady()
            }
        }
    }

    /// Saved songs for one server, by title.
    func copies(namespace: String) -> [OfflineSong] {
        // Reading `savedCopies` first keeps views observing it even when the sorted copy is reused.
        let copies = savedCopies
        if let sorted = sortedCopies[namespace] { return sorted }
        let sorted = Self.sorted(copies, namespace)
        sortedCopies[namespace] = sorted
        return sorted
    }

    /// Albums with at least one saved song for one server, by name.
    func downloadedAlbums(namespace: String) -> [Album] {
        _ = (savedCopies, savedAlbums)
        if let sorted = sortedAlbums[namespace] { return sorted }
        let albums = library.downloadedAlbums(namespace: namespace)
        sortedAlbums[namespace] = albums
        return albums
    }

    func localURL(songID: String, instance: Instance) -> URL? {
        let key = DownloadKey(namespace: DownloadKey.namespace(for: instance), songID: songID)
        let index = copyIndex ?? Dictionary(savedCopies.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        copyIndex = index
        guard let copy = index[key] else { return nil }
        let url = root.appendingPathComponent(copy.filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Where each song's audio, album, cover and lyrics are saved, for exporting. Albums are looked up
    /// once for the whole list rather than once per song.
    func exportSources(for copies: [OfflineSong]) -> [DownloadExportSource] {
        var albums: [String: Album] = [:]
        for saved in library.albums { albums["\(saved.namespace)/\(saved.album.id)"] = saved.album }
        return copies.map { copy in
            let album = copy.song.albumId.flatMap { albums["\(copy.key.namespace)/\($0)"] }
            let artwork = instances[copy.key.namespace].flatMap { instance in
                (copy.song.coverArt ?? album?.coverArt).map { artworkURL($0, instance: instance) }
            }
            return DownloadExportSource(
                copy: copy, url: root.appendingPathComponent(copy.filename), album: album,
                artworkURL: artwork, lyricsURL: lyricsURL(copy.key))
        }
    }

    /// The server a saved song came from, if it's still signed in.
    func instance(namespace: String) -> Instance? { instances[namespace] }

    func savedAlbum(_ id: String, namespace: String) -> Album? {
        savedAlbums.first { $0.namespace == namespace && $0.album.id == id }?.album
    }

    func savedSongs(albumID: String, namespace: String) -> [Song] {
        savedCopies.lazy.filter { $0.key.namespace == namespace && $0.song.albumId == albumID }.map(\.song).sorted {
            ($0.discNumber ?? 1, $0.track ?? 0, $0.title) < ($1.discNumber ?? 1, $1.track ?? 0, $1.title)
        }
    }

    func quality(namespace: String) -> DownloadQuality { library.preferences[namespace] ?? DownloadQuality() }

    func enqueue(_ songs: [Song], instance: Instance, quality: DownloadQuality, album: Album? = nil) {
        if deferUntilLoaded({ $0.enqueue(songs, instance: instance, quality: quality, album: album) }) { return }
        guard storageError == nil else { return }
        let namespace = DownloadKey.namespace(for: instance)
        instances[namespace] = instance
        var updated = library
        updated.preferences[namespace] = quality
        if let album { updated.remember(album, namespace: namespace) }
        updated.enqueue(songs, namespace: namespace, quality: quality)
        library = updated
        persist()
        pump()
    }

    func cancel(_ id: UUID) {
        if deferUntilLoaded({ $0.cancel(id) }) { return }
        // Remove the job first: late delegate/validation callbacks cannot resurrect it.
        library.jobs.removeAll { $0.id == id }
        active.removeValue(forKey: id)?.cancel()
        validations.removeValue(forKey: id)?.cancel()
        progress[id] = nil
        if let file = stagedFiles()[id] { try? FileManager.default.removeItem(at: file) }
        persist()
        pump()
        finishBackgroundEventsIfReady()
    }

    func retry(_ id: UUID) {
        if deferUntilLoaded({ $0.retry(id) }) { return }
        restart([id])
        pump()
    }

    private func resumeWaiting() {
        guard canTransfer else { return }
        restart(library.jobs.filter { $0.state == .waiting }.map(\.id))
    }

    func networkInterrupted(_ id: UUID) {
        if deferUntilLoaded({ $0.networkInterrupted(id) }) { return }
        active[id] = nil
        guard let index = library.jobs.firstIndex(where: { $0.id == id }) else { return }
        library.jobs[index].state = .waiting
        library.jobs[index].error = nil
        progress[id] = nil
        persist()
        pump()
    }

    /// Starts jobs again from the beginning, at the back of the queue. Jobs being checked are left alone.
    private func restart(_ ids: [UUID]) {
        let ids = Set(ids.filter { validations[$0] == nil })
        guard !ids.isEmpty else { return }
        var restarted: [DownloadJob] = []
        var jobs = library.jobs
        jobs.removeAll { job in
            guard ids.contains(job.id) else { return false }
            restarted.append(DownloadJob(key: job.key, song: job.song, quality: job.quality))
            return true
        }
        guard !restarted.isEmpty else { return }
        for id in ids {
            active.removeValue(forKey: id)?.cancel()
            progress[id] = nil
        }
        library.jobs = jobs + restarted
        persist()
    }

    func remove(_ key: DownloadKey) {
        if deferUntilLoaded({ $0.remove(key) }) { return }
        for job in library.jobs.filter({ $0.key == key }) { cancel(job.id) }
        let files = library.copies.filter { $0.key == key }.map { root.appendingPathComponent($0.filename) }
        library.copies.removeAll { $0.key == key }
        let lyrics = lyricsURL(key)
        // The files go once the index no longer points at them.
        persist { [weak self] in
            for file in files + [lyrics] { try? FileManager.default.removeItem(at: file) }
            self?.pruneArtwork(namespace: key.namespace)
        }
    }

    func removeNamespace(_ namespace: String) {
        if deferUntilLoaded({ $0.removeNamespace(namespace) }) { return }
        let ids = Set(library.jobs.filter { $0.key.namespace == namespace }.map { $0.id })
        let filenames = Set(library.copies.filter { $0.key.namespace == namespace }.map(\.filename))
        var updated = library
        updated.jobs.removeAll { $0.key.namespace == namespace }
        updated.copies.removeAll { $0.key.namespace == namespace }
        updated.albums.removeAll { $0.namespace == namespace }
        updated.preferences[namespace] = nil
        library = updated
        for id in ids {
            active.removeValue(forKey: id)?.cancel()
            validations.removeValue(forKey: id)?.cancel()
            progress[id] = nil
        }
        let root = root
        persist {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
                if filenames.contains(name) || name.hasPrefix(namespace + "-")
                    || Self.jobID(fromFilename: name).map(ids.contains) == true
                {
                    try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
                }
            }
        }
        pump()
        finishBackgroundEventsIfReady()
    }

    private func pump() {
        guard !reconciling, storageError == nil, canTransfer else { return }
        while active.count + validations.count < 2,
            let index = library.jobs.firstIndex(where: { $0.state == .queued && instances[$0.key.namespace] != nil })
        {
            let job = library.jobs[index]
            guard let instance = instances[job.key.namespace] else { break }
            do {
                var request = URLRequest(
                    url: try NavidromeAPI(instance: instance).downloadURL(job.song.id, quality: job.quality))
                request.allowsCellularAccess = !wifiOnly
                request.setValue("audio/*, application/octet-stream", forHTTPHeaderField: "Accept")
                let task = session.downloadTask(with: request)
                task.taskDescription = job.id.uuidString
                library.jobs[index].state = .transferring
                persist()
                active[job.id] = task
                task.resume()
            } catch { fail(job.id, message: friendlyError(error)) }
        }
    }

    func received(_ id: UUID, file: URL) {
        // A transfer finishing during launch: its job is only known once the index has been read.
        if deferUntilLoaded({ $0.received(id, file: file) }) { return }
        active[id] = nil
        guard library.jobs.contains(where: { $0.id == id }), !reconciling else {
            if !library.jobs.contains(where: { $0.id == id }) { try? FileManager.default.removeItem(at: file) }
            return
        }
        validate(id, file: file)
    }

    private func validate(_ id: UUID, file: URL) {
        guard let index = library.jobs.firstIndex(where: { $0.id == id }), validations[id] == nil else { return }
        let job = library.jobs[index]
        active[id] = nil
        library.jobs[index].state = .validating
        persist()
        validations[id] = Task { [weak self] in
            do {
                let validated = try await DownloadValidation.check(file, job: job)
                try Task.checkCancellation()
                guard let self, self.library.jobs.contains(where: { $0.id == id }) else { return }
                let filename = "\(id.uuidString).\(validated.extensionName)"
                let destination = self.root.appendingPathComponent(filename)
                try FileManager.default.moveItem(at: validated.file, to: destination)
                // If saving fails, the job is restored and this file is found again as a finished download.
                if let previous = self.library.complete(id, filename: filename, bytes: validated.bytes) {
                    let replaced = self.root.appendingPathComponent(previous.filename)
                    self.persist { try? FileManager.default.removeItem(at: replaced) }
                } else {
                    self.persist()
                }
            } catch {
                if !Task.isCancelled { self?.fail(id, message: friendlyError(error)) }
            }
            guard let self else { return }
            self.validations[id] = nil
            self.progress[id] = nil
            self.pump()
            self.cacheMetadata()
            self.finishBackgroundEventsIfReady()
        }
    }

    func fail(_ id: UUID, message: String) {
        if deferUntilLoaded({ $0.fail(id, message: message) }) { return }
        active[id] = nil
        guard let index = library.jobs.firstIndex(where: { $0.id == id }) else { return }
        library.jobs[index].state = .failed
        library.jobs[index].error = message
        progress[id] = nil
        if let file = stagedFiles()[id] { try? FileManager.default.removeItem(at: file) }
        persist()
        pump()
    }

    func updateProgress(_ id: UUID, written: Int64, expected: Int64) {
        guard active[id] != nil else { return }
        // Transcoded downloads often have no known length, so fall back to an estimate.
        let estimated = expected <= 0
        guard let total = estimated ? library.jobs.first(where: { $0.id == id })?.estimatedBytes : expected, total > 0
        else { return }
        let value = min(estimated ? 0.99 : 1, max(0, Double(written) / Double(total)))
        // Avoid invalidating song rows on every network packet.
        if abs((progress[id] ?? -1) - value) >= 0.01 { progress[id] = value }
    }

    /// Mirrors the index into the observed lists, replacing only the ones that changed. Unchanged
    /// arrays still share storage with the index, so the check is cheap.
    private func publish() {
        if !library.jobs.sharesStorage(with: jobs) { jobs = library.jobs }
        if !library.copies.sharesStorage(with: savedCopies) {
            savedCopies = library.copies
            let keys = Set(savedCopies.map(\.key))
            if keys != savedKeys { savedKeys = keys }
            sortedCopies = [:]
            sortedAlbums = [:]
            copyIndex = nil
            sortAhead()
        }
        if !library.albums.sharesStorage(with: savedAlbums) {
            savedAlbums = library.albums
            sortedAlbums = [:]
            sortAhead()
        }
    }

    /// Sorts what's saved off the main thread, so the page of downloads and the artists' pages needn't when
    /// they open. Waits for a pause in the changes, such as while an album downloads.
    private func sortAhead() {
        sorting?.cancel()
        sorting = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil, let library = self?.library else { return }
            let sorted = await Task.detached(priority: .utility) {
                Set(library.copies.map(\.key.namespace)).map { namespace in
                    (namespace, Self.sorted(library.copies, namespace), library.downloadedAlbums(namespace: namespace))
                }
            }.value
            guard !Task.isCancelled, let self else { return }
            for (namespace, copies, albums) in sorted {
                if sortedCopies[namespace] == nil { sortedCopies[namespace] = copies }
                if sortedAlbums[namespace] == nil { sortedAlbums[namespace] = albums }
            }
        }
    }

    private nonisolated static func sorted(_ copies: [OfflineSong], _ namespace: String) -> [OfflineSong] {
        copies.filter { $0.key.namespace == namespace }
            .sorted { $0.song.title.localizedStandardCompare($1.song.title) == .orderedAscending }
    }

    /// Saves the index off the main thread, so a large library never costs a frame. Changes made while
    /// a save is running are written together once it finishes. `then` runs only after a save that
    /// includes this change succeeds, so files the saved index still points at are never deleted early.
    /// If saving fails, the index goes back to the last saved version until storage is retried.
    private func persist(then action: (() -> Void)? = nil) {
        // Never writes over the saved index before it has been read.
        guard loaded, storageError == nil else { return }
        unsaved = true
        if let action { afterSave.append(action) }
        guard writer == nil else { return }
        let url = root.appendingPathComponent("library.json")
        writer = Task { [weak self] in
            // Finishes the save even if the app is leaving the foreground.
            let background = BackgroundActivity(name: "Save downloads")
            defer { background.end() }
            while let self, self.unsaved, self.storageError == nil {
                self.unsaved = false
                let snapshot = self.library
                let actions = self.afterSave
                self.afterSave = []
                let failure = await Task.detached(priority: .utility) { () -> (any Error)? in
                    do {
                        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
                        return nil
                    } catch { return error }
                }.value
                if let failure {
                    self.afterSave = []
                    self.library = self.committedLibrary
                    self.storageError = "Couldn't save download storage. \(friendlyDownloadError(failure))"
                } else {
                    self.committedLibrary = snapshot
                    for action in actions { action() }
                }
            }
            self?.writer = nil
        }
    }

    func retryStorage() {
        guard storageError != nil else { return }
        do {
            library = try Self.readIndex(root: root)
            committedLibrary = library
            storageError = nil
            configure(instances: Array(instances.values))
        } catch { storageError = "Couldn't open download storage. \(friendlyDownloadError(error))" }
    }

    /// Downloaded audio not yet in the index, by job, from one look at the folder. This also finds a
    /// checked file moved into place just before the app quit or a save failed.
    private func stagedFiles() -> [UUID: URL] {
        let saved = Set(library.copies.map(\.filename))
        var staged: [UUID: URL] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where !saved.contains(name)
        {
            if let id = Self.jobID(fromFilename: name) { staged[id] = root.appendingPathComponent(name) }
        }
        return staged
    }

    /// The job a file in the downloads folder belongs to, from names like `<job id>.staged.part`.
    private static func jobID(fromFilename name: String) -> UUID? {
        guard let dot = name.firstIndex(of: ".") else { return nil }
        return UUID(uuidString: String(name[..<dot]))
    }

    func finishedBackgroundEvents() {
        backgroundEventsFinished = true
        finishBackgroundEventsIfReady()
    }

    private func pruneUnreferencedFiles() {
        guard storageError == nil else { return }
        let saved = Set(library.copies.map(\.filename))
        let jobs = Set(library.jobs.map(\.id))
        let namespaces = instances.keys.map { $0 + "-" }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            // Hidden names include the temporary file of an index save that may be running right now.
            if name.hasPrefix(".") || name == "library.json" || saved.contains(name)
                || Self.jobID(fromFilename: name).map(jobs.contains) == true
                || namespaces.contains(where: { name.hasPrefix($0) })
            {
                continue
            }
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }

    func attachBackgroundCompletion(_ completion: @escaping () -> Void) {
        backgroundCompletion = completion
        finishBackgroundEventsIfReady()
    }

    private func finishBackgroundEventsIfReady() {
        guard backgroundEventsFinished, validations.isEmpty, !reconciling, let completion = backgroundCompletion else {
            return
        }
        backgroundEventsFinished = false
        backgroundCompletion = nil
        completion()
    }

    // Optional metadata is independent of successful audio downloads.
    func artworkURL(_ id: String, instance: Instance) -> URL {
        root.appendingPathComponent("\(DownloadKey.namespace(for: instance))-art-\(Self.digest(id)).image")
    }

    private static func digest(_ value: String) -> String { SubsonicToken.hash(password: value, salt: "") }

    private func lyricsURL(_ key: DownloadKey) -> URL {
        root.appendingPathComponent("\(key.namespace)-lyrics-\(Self.digest(key.songID)).json")
    }

    func lyrics(songID: String, instance: Instance) -> [StructuredLyrics]? {
        let key = DownloadKey(namespace: DownloadKey.namespace(for: instance), songID: songID)
        guard let data = try? Data(contentsOf: lyricsURL(key)) else { return nil }
        return try? JSONDecoder().decode([StructuredLyrics].self, from: data)
    }

    private func cacheMetadata() {
        guard metadataTask == nil, canTransfer else { return }
        let copies = library.copies.filter { !metadataChecked.contains($0.key) }
        guard !copies.isEmpty else { return }
        let cachedKeys = Set(copies.map(\.key))
        metadataTask = Task { [weak self] in
            defer {
                self?.metadataTask = nil
                if let self, self.canTransfer,
                    Task.isCancelled
                        || self.library.copies.contains(where: { current in
                            !cachedKeys.contains(current.key) && !self.metadataChecked.contains(current.key)
                        })
                {
                    self.cacheMetadata()
                }
            }
            for (index, copy) in copies.enumerated() {
                if index.isMultiple(of: 8) { await Task.yield() }
                guard let self, !Task.isCancelled, self.canTransfer else { return }
                let key = copy.key
                guard let instance = self.instances[key.namespace] else { continue }
                let api = NavidromeAPI(instance: instance)
                if let albumID = copy.song.albumId, self.savedAlbum(albumID, namespace: key.namespace) == nil,
                    let album = try? await api.album(albumID), self.savedKeys.contains(key)
                {
                    self.library.remember(album, namespace: key.namespace)
                    self.persist()
                }
                let artIDs = Set(
                    [
                        copy.song.coverArt,
                        copy.song.albumId.flatMap { self.savedAlbum($0, namespace: key.namespace)?.coverArt },
                    ].compactMap { $0 })
                for artID in artIDs {
                    let url = self.artworkURL(artID, instance: instance)
                    if !FileManager.default.fileExists(atPath: url.path),
                        let data = try? await api.artwork(artID, size: 1200),
                        self.savedKeys.contains(key)
                    {
                        await Self.write(data, to: url)
                    }
                }
                let lyricsURL = self.lyricsURL(key)
                if !FileManager.default.fileExists(atPath: lyricsURL.path),
                    let lyrics = try? await api.lyrics(for: copy.song),
                    self.savedKeys.contains(key), let data = try? JSONEncoder().encode(lyrics)
                {
                    await Self.write(data, to: lyricsURL)
                }
                if !Task.isCancelled, self.canTransfer { self.metadataChecked.insert(key) }
            }
        }
    }

    private static func write(_ data: Data, to url: URL) async {
        await Task.detached(priority: .utility) { try? data.write(to: url, options: .atomic) }.value
    }

    private func pruneArtwork(namespace: String) {
        let used = Set(
            library.copies.filter { $0.key.namespace == namespace }.flatMap { copy in
                [copy.song.coverArt, copy.song.albumId.flatMap { savedAlbum($0, namespace: namespace)?.coverArt }]
                    .compactMap { $0 }.map(Self.digest)
            })
        let prefix = namespace + "-art-"
        for file in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            if file.lastPathComponent.hasPrefix(prefix),
                !used.contains(String(file.deletingPathExtension().lastPathComponent.dropFirst(prefix.count)))
            {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}

extension Array {
    /// Whether both arrays use the same storage, which means neither changed since one was copied
    /// from the other. Unlike `==`, this takes constant time.
    func sharesStorage(with other: Self) -> Bool {
        count == other.count
            && withUnsafeBufferPointer { lhs in other.withUnsafeBufferPointer { $0.baseAddress == lhs.baseAddress } }
    }
}
