import Foundation
import Observation
import GevunCore

@MainActor
@Observable
final class ListeningSessionStore {
    var automatic = true {
        didSet {
            guard automatic != oldValue, let namespace else { return }
            UserDefaults.standard.set(automatic, forKey: PreferenceKey.queueSync(namespace))
            // The saved queue is still being read; once it's in, the server's is fetched if this is on.
            guard !loadingLocal else { return }
            restoreTask?.cancel()
            generation = UUID(); fetching = false
            worker?.cancel(); worker = nil
            if automatic {
                initialFetchPending = true; startupRevision = player?.interactionRevision ?? 0; fetch()
            } else {
                worker?.cancel(); pending = nil
            }
        }
    }
    private(set) var status: String?
    @ObservationIgnored private weak var player: PlayerStore?
    @ObservationIgnored private var api: NavidromeAPI?
    @ObservationIgnored private var namespace: String?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var startupRevision = 0
    @ObservationIgnored private var initialFetchPending = true
    @ObservationIgnored private var fetching = false
    /// True while this device's saved queue is being read, so the server's isn't fetched before it.
    @ObservationIgnored private var loadingLocal = false
    @ObservationIgnored private var restoreTask: Task<Void, Never>?
    @ObservationIgnored private var lastFetch = Date.distantPast
    @ObservationIgnored private var lastUpload = Date.distantPast
    /// After a failed upload, routine saves wait until this time so an unreachable server isn't asked every 5 seconds.
    @ObservationIgnored private var retryAfter = Date.distantPast
    @ObservationIgnored private var pending: ListeningSession?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var changeTask: Task<Void, Never>?
    @ObservationIgnored private var unsaved: (snapshot: ListeningSession, url: URL)?
    @ObservationIgnored private var saving: Task<Void, Never>?
    private let directory: URL

    init(player: PlayerStore) {
        self.player = player
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ListeningSessions", isDirectory: true)
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                self?.checkpoint()
            }
        }
    }

    func configure(_ api: NavidromeAPI?) {
        worker?.cancel(); changeTask?.cancel(); restoreTask?.cancel()
        generation = UUID(); pending = nil; fetching = false; worker = nil
        self.api = api
        namespace = api.map { DownloadKey.namespace(for: $0.instance) }
        initialFetchPending = true
        lastFetch = .distantPast; lastUpload = .distantPast; retryAfter = .distantPast; status = nil
        guard let namespace, let player else {
            loadingLocal = false
            return
        }
        // A long queue can take a while to read, so it's read off the main thread and launch doesn't
        // wait for it. The mini player appears once it's in.
        loadingLocal = true
        automatic = UserDefaults.standard.object(forKey: PreferenceKey.queueSync(namespace)) as? Bool ?? true
        let generation = generation
        let url = file(namespace)
        let revision = player.interactionRevision
        restoreTask = Task { [weak self] in
            let saved = await Task.detached(priority: .userInitiated) {
                (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(ListeningSession.self, from: $0) }
            }.value
            guard let self, self.generation == generation, let player = self.player else { return }
            self.loadingLocal = false
            // Something chosen in the meantime wins over the saved queue.
            if let saved, saved.isValid, player.interactionRevision == revision { player.restorePaused(saved) }
            self.startupRevision = player.interactionRevision
            if self.automatic { self.fetch() }
        }
    }

    func changed() {
        changeTask?.cancel()
        changeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            self?.checkpoint(urgent: true)
        }
    }

    func checkpoint(urgent: Bool = false) {
        if automatic && initialFetchPending && Date().timeIntervalSince(lastFetch) >= 30 { fetch() }
        guard let player, let namespace, player.current != nil else { return }
        guard urgent || player.isPlaying || pending != nil else { return }
        let snapshot = ListeningSession(queue: player.queue, position: player.elapsed)
        save(snapshot, to: file(namespace))
        guard automatic else { return }
        if initialFetchPending {
            if Date().timeIntervalSince(lastFetch) >= 30 { fetch() }
            return
        }
        guard urgent || (player.isPlaying && Date().timeIntervalSince(lastUpload) >= 15) || pending != nil else {
            return
        }
        pending = snapshot
        if !urgent && Date() < retryAfter { return }
        upload()
    }

    func saveManually() async {
        startupRevision = -1
        guard let player, player.current != nil else { return }
        pending = ListeningSession(queue: player.queue, position: player.elapsed)
        upload()
        await worker?.value
    }

    func remove(instance: Instance) {
        let namespace = DownloadKey.namespace(for: instance)
        if unsaved?.url == file(namespace) { unsaved = nil }
        try? FileManager.default.removeItem(at: file(namespace))
        UserDefaults.standard.removeObject(forKey: PreferenceKey.queueSync(namespace))
    }

    private func file(_ namespace: String) -> URL { directory.appendingPathComponent(namespace + ".json") }

    /// Writes the position off the main thread, so encoding a long queue never costs a frame. Only the
    /// newest snapshot is written; ones taken while a write is running are replaced, not queued.
    private func save(_ snapshot: ListeningSession, to url: URL) {
        unsaved = (snapshot, url)
        guard saving == nil else { return }
        let directory = directory
        saving = Task { [weak self] in
            // Finishes the write even if the app is leaving the foreground.
            let background = BackgroundActivity(name: "Save listening position")
            defer { background.end() }
            while let (snapshot, url) = self?.takeUnsaved() {
                let saved = await Task.detached(priority: .utility) {
                    do {
                        try FileManager.default.createDirectory(
                            at: directory, withIntermediateDirectories: true,
                            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
                        return true
                    } catch { return false }
                }.value
                if !saved { self?.status = "Couldn't save the listening position on this device." }
            }
            self?.saving = nil
        }
    }

    private func takeUnsaved() -> (ListeningSession, URL)? {
        defer { unsaved = nil }
        return unsaved
    }

    private func fetch() {
        guard automatic, !fetching, !loadingLocal, let api else { return }
        fetching = true; lastFetch = Date()
        let generation = generation
        restoreTask = Task { [weak self] in
            do {
                let saved = try await api.savedQueue()
                guard let self, self.generation == generation, self.automatic else { return }
                self.fetching = false; self.initialFetchPending = false
                if let player = self.player, player.interactionRevision == self.startupRevision,
                    let saved, !saved.songs.isEmpty
                {
                    var queue = player.queue
                    if queue.songs.map(\.id) == saved.songs.map(\.id) {
                        queue.select(saved.index)
                    } else {
                        queue.replace(saved.songs, startingAt: saved.index)
                    }
                    player.restorePaused(ListeningSession(queue: queue, position: saved.seconds))
                }
                self.status = nil
                self.checkpoint(urgent: self.player?.interactionRevision != self.startupRevision)
            } catch {
                guard let self, self.generation == generation else { return }
                self.fetching = false
                self.status = "Using the queue on this device. Server sync will retry."
            }
        }
    }

    private func upload() {
        guard worker == nil, let api else { return }
        let generation = generation
        worker = Task { [weak self] in
            guard let self else { return }
            defer { if self.generation == generation { self.worker = nil } }
            while let snapshot = self.pending, self.generation == generation, !Task.isCancelled {
                self.pending = nil
                do {
                    try await api.saveQueue(
                        songs: snapshot.queue.songs, index: snapshot.queue.index, position: snapshot.position)
                    guard self.generation == generation, !Task.isCancelled else { return }
                    self.lastUpload = Date(); self.retryAfter = .distantPast
                    self.status = "Queue saved to Navidrome."
                } catch {
                    guard self.generation == generation, !Task.isCancelled else { return }
                    if self.pending == nil { self.pending = snapshot }
                    self.retryAfter = Date().addingTimeInterval(30)
                    self.status = "Server sync couldn't finish. Your queue is saved on this device."
                    return
                }
            }
        }
    }
    deinit { timer?.cancel(); worker?.cancel(); changeTask?.cancel(); restoreTask?.cancel() }
}
