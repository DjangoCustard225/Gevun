import AVFoundation
import MediaPlayer
import SwiftUI
import GevunCore

/// Library, queue and accessory views observe controls without observing the playback clock.
/// Views only redraw for the properties they read: song rows read `currentID`, so play, pause and
/// buffering changes redraw the playing row alone.
@MainActor
@Observable
final class PlaybackInterfaceState {
    fileprivate(set) var queue = PlaybackQueue()
    /// The playing song's ID, changed only when a different song starts.
    private(set) var currentID: String?
    /// Changed only when the first song starts or the last one goes.
    private(set) var hasSong = false
    var current: Song? { queue.current }
    fileprivate(set) var expanded = false
    fileprivate(set) var isPlaying = false
    fileprivate(set) var buffering = false
    fileprivate(set) var error: String?
    /// Changes each time a song starts, even the same one again.
    fileprivate(set) var playbackID = UUID()
    fileprivate(set) var duration: Double = 0
    fileprivate(set) var canSeek = false
    /// The time played in whole seconds. What moves more smoothly follows `PlayerStore.elapsed` by itself.
    fileprivate(set) var seconds = 0
    /// The playing audio's levels, which drive the visualizer beside the playing song.
    let levels = AudioLevelMeter()

    fileprivate func update(queue: PlaybackQueue) {
        self.queue = queue
        if currentID != queue.current?.id { currentID = queue.current?.id }
        if hasSong != (currentID != nil) { hasSong.toggle() }
    }
}

@MainActor
final class PlayerStore {
    let interface = PlaybackInterfaceState()
    lazy var listening = ListeningSessionStore(player: self)
    private(set) var interactionRevision = 0
    private(set) var queue = PlaybackQueue() {
        didSet {
            interface.update(queue: queue)
            lookahead = nil
            listening.changed()
        }
    }
    @Published private(set) var isPlaying = false {
        didSet { if interface.isPlaying != isPlaying { interface.isPlaying = isPlaying } }
    }
    private(set) var buffering = false {
        didSet { if interface.buffering != buffering { interface.buffering = buffering } }
    }
    @Published private(set) var elapsed: Double = 0 {
        didSet {
            let seconds = elapsed.isFinite ? Int(elapsed) : 0
            if interface.seconds != seconds { interface.seconds = seconds }
        }
    }
    private(set) var duration: Double = 0 {
        didSet { if interface.duration != duration { interface.duration = duration } }
    }
    private(set) var canSeek = false {
        didSet { if interface.canSeek != canSeek { interface.canSeek = canSeek } }
    }
    private(set) var playbackID = UUID() { didSet { interface.playbackID = playbackID } }
    var error: String? {
        didSet { if interface.error != error { interface.error = error } }
    }
    @Published var expanded = false {
        didSet {
            if interface.expanded != expanded { interface.expanded = expanded }
        }
    }
    /// One player and the song it has loaded.
    private final class Deck {
        let player = AVPlayer()
        var song: Song?
        var audio: SongAudio?
        var periodic: Any?
        var timeControlObservation: NSKeyValueObservation?
    }
    private var deck = Deck()
    /// Holds the next song before a crossfade, and the previous one while it fades out.
    private var spare = Deck()
    private var player: AVPlayer { deck.player }
    /// The next song, once it's time to get it ready for a crossfade.
    private var upcoming: UpcomingSong?
    /// Where in the current song the previous one has faded out, while it's still playing under it.
    private var fadeEnd: Double?
    /// Temporary files of streamed songs that were saved ahead of a crossfade.
    private var streamFiles: Set<URL> = []
    /// The queue after an automatic advance, worked out when first needed.
    private var lookahead: (queue: PlaybackQueue?, connected: Bool)?
    private var api: NavidromeAPI?
    private var itemStatusObservation: NSKeyValueObservation?
    private var notifications: [NSObjectProtocol] = []
    private var remoteCommands: RemotePlaybackCommands?
    private var artworkTask: Task<Void, Never>?
    private var assetTimingTask: Task<Void, Never>?
    private let artwork: ArtworkCache
    private let motionArtwork: MotionArtworkStore
    private let downloads: DownloadStore
    private var mediaArtwork: MPMediaItemArtwork?
    private var silence: AVAudioPlayer?
    private var artworkRevision: UUID?
    private var publication = NowPlayingPublication()
    private var timeline = PlaybackTimeline()
    private var scrobbled = false
    private var resumeAfterInterruption = false
    private var wantsPlayback = false
    private var resumePosition: Double?
    private var atEnd = false
    private var endDuringSeek = false
    /// The next streamed track, opened shortly before it's needed so the change doesn't wait on the server.
    private var preloaded: (songID: String, quality: String, asset: AVURLAsset)?
    private var preloadTask: Task<Void, Never>?
    /// A next song already checked and found on the device, so the check isn't repeated every tick.
    private var preloadSkippedID: String?
    /// Automatic reconnects for the current track after its stream broke off.
    private var recoveryAttempts = 0
    private var recoveryTask: Task<Void, Never>?
    private static let maximumRecoveryAttempts = 3
    let scrobbles = ScrobbleQueue()
    var current: Song? { queue.current }

    init(artwork: ArtworkCache, motionArtwork: MotionArtworkStore, downloads: DownloadStore) {
        self.artwork = artwork
        self.motionArtwork = motionArtwork
        self.downloads = downloads
        interface.playbackID = playbackID
        StreamFiles.removeAll()
        configurePlayerObservation()
        configureAudioObservation()
        remoteCommands = RemotePlaybackCommands(player: self)
        motionArtwork.onChange = { [weak self] in self?.updateNowPlaying(force: true) }
    }

    private func configurePlayerObservation() {
        for deck in [deck, spare] {
            deck.periodic = deck.player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main
            ) { [weak self, weak player = deck.player] _ in
                // This callback is delivered on main. Read the current item/time now rather than
                // enqueueing a captured timestamp that may belong to an earlier seek or track.
                MainActor.assumeIsolated {
                    guard let self, self.player === player else { return }
                    self.tick()
                }
            }
            deck.timeControlObservation = deck.player.observe(\.timeControlStatus, options: [.initial, .new]) {
                [weak self] player, _ in
                Task { @MainActor in
                    guard let self, self.player === player else { return }
                    self.refreshState()
                    self.tick()
                    self.updateNowPlaying()
                }
            }
        }
        observeCurrentItem(AVPlayerItem.didPlayToEndTimeNotification) { $0.didReachEnd($1) }
        observeCurrentItem(AVPlayerItem.timeJumpedNotification) { store, _ in
            guard store.timeline.pendingSeek == nil else { return }
            store.tick()
            store.updateNowPlaying(force: true)
        }
        observeCurrentItem(AVPlayerItem.failedToPlayToEndTimeNotification) { store, _ in
            store.recover(or: "Playback was interrupted by the server. Try this track again.")
        }
    }

    private func refreshState() {
        let status = player.timeControlStatus
        // The system calls a song paused until it starts to load, which would flash by on every skip.
        let opening = wantsPlayback && status == .paused && player.currentItem?.status == .unknown
        let playing = status == .playing, waiting = status == .waitingToPlayAtSpecifiedRate || opening
        if isPlaying != playing { isPlaying = playing }
        if buffering != waiting { buffering = waiting }
    }

    /// Runs `handler` on the main actor when `name` is posted for the item that is playing now.
    private func observeCurrentItem(
        _ name: Notification.Name, _ handler: @escaping @MainActor (PlayerStore, AVPlayerItem) -> Void
    ) {
        notifications.append(
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] event in
                Task { @MainActor in
                    guard let self, let item = event.object as? AVPlayerItem, item === self.player.currentItem else {
                        return
                    }
                    handler(self, item)
                }
            })
    }

    private func configureAudioObservation() {
        notifications.append(
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: .main
            ) { [weak self] event in
                guard
                    let context = event.userInfo?[AVAudioSession.deactivationContextKey]
                        as? AVAudioSession.DeactivationContext,
                    context.source == .system
                else { return }
                Task { @MainActor in
                    guard let self else { return }
                    self.resumeAfterInterruption = self.resumeAfterInterruption || self.wantsPlayback
                    self.wantsPlayback = false
                    self.pauseAudio()
                }
            })
        notifications.append(
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.resumptionRecommendationNotification, object: nil, queue: .main
            ) { [weak self] event in
                guard
                    let context = event.userInfo?[AVAudioSession.resumptionContextKey]
                        as? AVAudioSession.ResumptionContext
                else { return }
                let shouldResume = context.recommendation == .shouldResume
                Task { @MainActor in
                    guard let self, self.resumeAfterInterruption else { return }
                    self.resumeAfterInterruption = false
                    if shouldResume { self.resume() } else { self.wantsPlayback = false }
                }
            })
        notifications.append(
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
            ) { [weak self] event in
                let reason = event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    Task { @MainActor in self?.pause() }
                }
            })
    }

    func configure(api: NavidromeAPI?) { self.api = api; listening.configure(api) }
    /// Plays `songs` from `index`. That exact song is tried even offline, since it was chosen.
    func play(_ songs: [Song], at index: Int = 0, shuffle: Bool = false) {
        play(songs, at: index, shuffle: shuffle, skippingUnavailable: false)
    }

    /// Starts `songs` from the top, or from a random track when shuffling. Offline, it starts at the
    /// first song that's downloaded.
    func start(_ songs: [Song], shuffle: Bool = false) {
        let index = shuffle && !songs.isEmpty ? Int.random(in: songs.indices) : 0
        play(songs, at: index, shuffle: shuffle, skippingUnavailable: true)
    }

    private func play(_ songs: [Song], at index: Int, shuffle: Bool, skippingUnavailable skip: Bool) {
        interacted()
        guard !songs.isEmpty else { return }
        var updated = queue
        updated.replace(songs, startingAt: index, shuffle: shuffle)
        queue = skip ? skippingUnavailable(updated) : updated
        loadCurrent()
    }

    /// Offline, steps past songs that aren't downloaded, so a list keeps playing what's on the device.
    /// Online, or when nothing further is downloaded, the queue is returned unchanged.
    private func skippingUnavailable(_ queue: PlaybackQueue, backward: Bool = false) -> PlaybackQueue {
        guard !downloads.connected, let api else { return queue }
        var candidate = queue
        for _ in candidate.songs.indices {
            guard let song = candidate.current else { break }
            if downloads.localURL(songID: song.id, instance: api.instance) != nil { return candidate }
            if backward {
                guard candidate.previous() else { break }
            } else {
                guard candidate.advance() else { break }
            }
        }
        return queue
    }

    /// Queues songs in order, right after the current one or at the end.
    func add(_ songs: [Song], next: Bool) {
        if current == nil {
            play(songs)
        } else {
            queue.append(songs, next: next)
            interacted()
        }
    }

    /// Marks a user action so a pending queue restore doesn't overwrite it.
    private func interacted() {
        interactionRevision += 1
        listening.changed()
    }

    func select(_ index: Int) {
        interacted()
        guard queue.songs.indices.contains(index) else { return }
        queue.select(index)
        loadCurrent()
    }

    func toggle() { wantsPlayback ? pause() : resume() }
    func pause() {
        interacted()
        wantsPlayback = false
        resumeAfterInterruption = false
        pauseAudio()
        refreshState()
        tick()
        listening.checkpoint(urgent: true)
        updateNowPlaying()
    }
    func resume() {
        interacted()
        guard current != nil else { return }
        if player.currentItem == nil || recoveryTask != nil {
            loadCurrent(startAt: elapsed)
            return
        }
        if error != nil {
            retry()
            return
        }
        do {
            try activateAudio()
            resumeAfterInterruption = false
            if atEnd { seek(0) }
            wantsPlayback = true
            if resumePosition == nil { playAudio() }
            updateNowPlaying()
        } catch { fail("Audio playback could not start. Try again.") }
    }

    private func playAudio() {
        player.play()
        if fadeEnd != nil { spare.player.play() }
    }
    private func pauseAudio() {
        player.pause()
        if fadeEnd != nil { spare.player.pause() }
    }

    /// Tries the current song again from where it stopped.
    func retry() { loadCurrent(startAt: atEnd ? 0 : elapsed) }
    func seek(_ seconds: Double) {
        interacted()
        guard let item = player.currentItem, item.status == .readyToPlay else { return }
        refreshTiming(for: item)
        guard canSeek else { return }
        guard let request = timeline.beginSeek(to: seconds) else { return }
        let playbackID = playbackID
        atEnd = false
        endDuringSeek = false
        // A jump ends the fade that's playing, and the next one is worked out again from the new place.
        finishFade()
        disarmCrossfade()
        publishTimeline()
        // Mark the new request before cancelling: cancellation can immediately complete an old seek.
        item.cancelPendingSeeks()
        player.seek(
            to: CMTime(seconds: request.target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero
        ) { [weak self, weak item] finished in
            Task { @MainActor in
                guard let self, let item, self.playbackID == playbackID, self.player.currentItem === item,
                    self.timeline.completeSeek(request, at: item.currentTime().seconds)
                else { return }
                self.publishTimeline()
                self.listening.checkpoint(urgent: true)
                self.updateNowPlaying()
                let reachedEnd = self.endDuringSeek
                self.endDuringSeek = false
                if finished && reachedEnd { self.didReachEnd(item) }
            }
        }
        updateNowPlaying()
    }

    func previous() {
        interacted()
        if elapsed > 3 {
            seek(0)
        } else {
            var updated = queue
            if updated.previous() {
                queue = skippingUnavailable(updated, backward: true)
                loadCurrent()
            } else {
                seek(0)
            }
        }
    }

    func next(automatic: Bool = false) {
        interacted()
        if automatic && queue.repeatMode == .one && replayCurrent() { return }
        var updated = queue
        if updated.advance(automatic: automatic) {
            queue = skippingUnavailable(updated)
            loadCurrent()
        } else if automatic {
            pause()
            atEnd = true
            tick()
        }
    }

    /// Starts the loaded song again without reopening it, so Repeat One loops with no gap.
    private func replayCurrent() -> Bool {
        guard let item = player.currentItem, item.status == .readyToPlay, canSeek, error == nil else { return false }
        scrobbled = false
        timeline.reset(duration: duration)
        publishTimeline()
        seek(0)
        wantsPlayback = true
        player.play()
        return true
    }

    /// Removes a song from Up Next; `index` is its position in the queue.
    func removeFromUpNext(at index: Int) {
        interacted()
        queue.removeUpcoming(at: [index])
    }

    func moveInUpNext(from source: Int, to destination: Int) {
        interacted()
        queue.moveUpcoming(from: source, to: destination)
    }

    /// Empties everything after the playing song.
    func clearUpNext() {
        interacted()
        queue.clearUpcoming()
    }

    func toggleShuffle() {
        interacted()
        queue.toggleShuffle()
    }

    func cycleRepeat() {
        interacted()
        switch queue.repeatMode {
        case .off: queue.repeatMode = .all
        case .all: queue.repeatMode = .one
        case .one: queue.repeatMode = .off
        }
    }

    func stop() {
        playbackID = UUID()
        resumePosition = nil
        timeline.reset(duration: 0)
        wantsPlayback = false
        resumeAfterInterruption = false
        atEnd = false
        endDuringSeek = false
        canSeek = false
        unload()
        clearPreload()
        mediaArtwork = nil
        artworkRevision = nil
        publication.reset()
        queue = PlaybackQueue()
        elapsed = 0
        duration = 0
        isPlaying = false
        buffering = false
        error = nil
        expanded = false
        motionArtwork.follow(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Stops what's playing. The next song stays open, since it may be the one about to play.
    private func unload() {
        cancelItemWork()
        finishFade()
        player.currentItem?.cancelPendingSeeks()
        player.pause()
        player.replaceCurrentItem(with: nil)
        deck.song = nil
        deck.audio = nil
    }

    private func cancelItemWork() {
        recoveryTask?.cancel()
        recoveryTask = nil
        itemStatusObservation = nil
        assetTimingTask?.cancel()
        assetTimingTask = nil
        artworkTask?.cancel()
        artworkTask = nil
    }

    /// Describes the app's audio to the system without interrupting what other apps are playing.
    private func configureAudio() throws {
        let session = AVAudioSession.sharedInstance()
        // Setting it again would hold up the interface each time playback starts.
        guard session.category != .playback || session.routeSharingPolicy != .longFormAudio else { return }
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
    }

    /// Makes the song that's paused show in the system's list of speakers. iOS names only the last app that
    /// played something, and a song from an earlier launch hasn't, so this plays a moment of silence. It
    /// leaves other apps' music alone.
    func claimNowPlaying() {
        guard current != nil, !wantsPlayback, !AVAudioSession.sharedInstance().isOtherAudioPlaying else { return }
        do {
            try activateAudio()
            let silence = try silence ?? AVAudioPlayer(data: Self.silentClip)
            self.silence = silence
            silence.currentTime = 0
            silence.play()
            updateNowPlaying(force: true)
        } catch { /* The list of speakers still works without the song's name. */  }
    }

    /// Half a second of silence, as a WAV file.
    private static let silentClip: Data = {
        let rate: UInt32 = 8000, size = rate
        func bytes(_ value: some FixedWidthInteger) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var clip = Data("RIFF".utf8) + bytes(36 + size) + Data("WAVEfmt ".utf8) + bytes(UInt32(16))
        clip += bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(rate) + bytes(rate * 2) + bytes(UInt16(2))
        clip += bytes(UInt16(16)) + Data("data".utf8) + bytes(size)
        return clip + Data(count: Int(size))
    }()

    private func activateAudio() throws {
        try configureAudio()
        try AVAudioSession.sharedInstance().setActive(true)
    }

    func restorePaused(_ saved: ListeningSession) {
        guard saved.isValid else { return }
        unload()
        clearPreload()
        playbackID = UUID(); wantsPlayback = false; resumePosition = nil
        isPlaying = false; buffering = false; error = nil; canSeek = false; expanded = false
        queue = saved.queue
        timeline.reset(duration: Double(current?.duration ?? 0))
        timeline.restorePosition(saved.position)
        publishTimeline()
        mediaArtwork = nil
        artworkRevision = nil
        // The lock screen and the list of speakers show the song before it's played.
        try? configureAudio()
        updateNowPlaying()
        if let id = current?.coverArt, let api { loadArtwork(id: id, api: api, playbackID: playbackID) }
    }

    func restore(_ saved: SavedPlayQueue) {
        interacted()
        guard !saved.songs.isEmpty else { return }
        queue.replace(saved.songs, startingAt: saved.index)
        loadCurrent(startAt: saved.seconds)
    }

    private func loadCurrent(startAt: Double = 0, recovering: Bool = false) {
        guard let song = current, let api else { return }
        if !recovering { recoveryAttempts = 0 }
        unload()
        begin(song, at: startAt)
        resumePosition = startAt > 0 ? startAt : nil
        resumeAfterInterruption = false
        wantsPlayback = false
        do {
            try activateAudio()
            let localURL = downloads.localURL(songID: song.id, instance: api.instance)
            guard localURL != nil || downloads.connected else {
                fail("This song isn't downloaded. Connect to your server to play it.")
                return
            }
            let quality = streamingQuality
            let asset: AVURLAsset
            if localURL == nil, let preloaded, preloaded.songID == song.id,
                preloaded.quality == quality.storageValue
            {
                asset = preloaded.asset
            } else {
                asset = .precise(try localURL ?? api.streamURL(song.id, quality: quality))
            }
            let item = AVPlayerItem(asset: asset)
            let audio = SongAudio(meter: interface.levels)
            deck.song = song
            deck.audio = audio
            applyGain(to: deck)
            player.replaceCurrentItem(with: item)
            clearPreload()
            wantsPlayback = true
            follow(item, asset: asset, song: song, api: api)
            if resumePosition == nil { player.play() }
            updateNowPlaying()
            Task { await audio.attach(to: item, asset: asset) }
        } catch { fail("Playback could not start. Check the server connection and try again.") }
    }

    /// Starts the clock and everything else kept per song over, for `song` playing from `position`.
    private func begin(_ song: Song, at position: Double) {
        playbackID = UUID()
        timeline.reset(duration: Double(song.duration ?? 0))
        timeline.restorePosition(position)
        publishTimeline()
        error = nil
        canSeek = false
        resumePosition = nil
        atEnd = false
        endDuringSeek = false
        scrobbled = false
        mediaArtwork = nil
        artworkRevision = nil
        motionArtwork.follow(song, next: queue.upcoming.first)
    }

    /// Watches the current player's new item, and loads what goes with it.
    private func follow(_ item: AVPlayerItem, asset: AVURLAsset, song: Song, api: NavidromeAPI) {
        let playbackID = playbackID
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.playbackID == playbackID, self.player.currentItem === item else { return }
                self.refreshTiming(for: item)
                if item.status == .readyToPlay, let position = self.resumePosition {
                    self.resumePosition = nil
                    self.seek(position)
                    if self.wantsPlayback { self.player.play() }
                }
                if item.status != .failed {
                    self.refreshState()
                } else {
                    self.recover(
                        or:
                            "This file couldn't be played. Check the connection or download it again in a supported format."
                    )
                }
            }
        }
        loadPreciseTiming(asset: asset, item: item, playbackID: playbackID)
        interface.levels.reset()
        deck.audio?.setMetering(true)
        if let id = song.coverArt { loadArtwork(id: id, api: api, playbackID: playbackID) }
    }

    private var streamingQuality: DownloadQuality { PlaybackSettings.streamingQuality(onWiFi: downloads.onWiFi) }

    // MARK: ReplayGain

    /// Quieter songs are turned down by the player itself, so they start at the right volume. Raising a
    /// song isn't something the player can do, so that happens to its samples.
    private func applyGain(to deck: Deck) {
        guard let song = deck.song else { return }
        let volume = song.volume(for: PlaybackSettings.replayGain)
        deck.player.volume = min(1, volume)
        deck.audio?.setGain(max(1, volume))
    }

    /// Applies a changed ReplayGain setting to what's playing or about to.
    func refreshReplayGain() { [deck, spare].forEach(applyGain) }

    // MARK: Crossfade

    /// What the queue will be once this song ends, or nil when nothing follows.
    private var nextQueue: PlaybackQueue? {
        let connected = downloads.connected
        if let lookahead, lookahead.connected == connected { return lookahead.queue }
        var updated = queue
        let next = updated.advance(automatic: true) ? skippingUnavailable(updated) : nil
        lookahead = (next, connected)
        return next
    }

    /// Applies a changed crossfade setting; what comes next is made ready again.
    func refreshCrossfade() { clearPreload() }

    /// Gets the next song ready about a minute before it's needed, then starts it over the end of this one.
    private func prepareCrossfade(into song: Song, seconds: Double, api: NavidromeAPI) {
        let quality = streamingQuality
        if let upcoming, upcoming.song.id == song.id, upcoming.seconds == seconds,
            upcoming.quality == quality || upcoming.asset != nil
        {
            // Rather than miss the crossfade, a slow transfer gives way to streaming.
            if upcoming.asset == nil, duration - elapsed < seconds + 8 { upcoming.fetching?.cancel() }
            advanceCrossfade(upcoming)
            return
        }
        clearPreload()
        let next = UpcomingSong(song: song, quality: quality, seconds: seconds)
        upcoming = next
        let local = downloads.localURL(songID: song.id, instance: api.instance)
        next.fetching = Task {
            if let local { return local }
            return await StreamFiles.fetch(song, quality: quality, api: api)
        }
        let currentFile = (player.currentItem?.asset as? AVURLAsset)?.url
        next.preparing = Task { [weak self] in
            let fetched = await next.fetching?.value
            guard !Task.isCancelled, let self else {
                if local == nil, let fetched { StreamFiles.remove([fetched]) }
                return
            }
            if local == nil, let fetched { self.streamFiles.insert(fetched) }
            guard let url = fetched ?? (try? api.streamURL(song.id, quality: quality)) else { return }
            let asset = AVURLAsset.precise(url)
            next.asset = asset
            if local == nil { self.preloaded = (song.id, quality.storageValue, asset) }
            let measured = await Task.detached(priority: .utility) {
                (
                    ending: currentFile.flatMap { $0.isFileURL ? SongLoudness.ending(of: $0) : nil },
                    intro: url.isFileURL ? SongLoudness.intro(of: url) : 0
                )
            }.value
            next.ending = measured.ending ?? SongEnding()
            next.intro = measured.intro
            let length = (try? await asset.load(.duration))?.seconds ?? .nan
            next.duration = length.isFinite && length > 0 ? length : Double(song.duration ?? 0)
            let item = AVPlayerItem(asset: asset)
            let audio = SongAudio(meter: self.interface.levels)
            // Without its samples the song can't fade, so it starts when this one ends.
            guard await audio.attach(to: item, asset: asset), !Task.isCancelled, self.upcoming === next else { return }
            self.spare.song = song
            self.spare.audio = audio
            self.applyGain(to: self.spare)
            self.spare.player.replaceCurrentItem(with: item)
            next.item = item
            next.audio = audio
        }
        preloadArtwork(for: song, api: api)
    }

    /// Sets both songs up a few seconds ahead, since their audio is worked on before it's heard, then
    /// starts the next one at the right moment.
    private func advanceCrossfade(_ next: UpcomingSong) {
        guard let item = next.item, item.status == .readyToPlay, timeline.pendingSeek == nil, fadeEnd == nil else {
            return
        }
        if let plan = next.plan {
            if elapsed >= plan.fadeOut.start - 0.05 { startCrossfade(next, plan: plan) }
            return
        }
        func plan(earliest: Double) -> CrossfadePlan? {
            CrossfadePlan(
                seconds: next.seconds, duration: duration, ending: next.ending, nextDuration: next.duration,
                intro: next.intro, earliest: earliest)
        }
        guard let ideal = plan(earliest: 0), elapsed >= ideal.fadeOut.start - 3,
            let plan = plan(earliest: elapsed + 1)
        else { return }
        next.plan = plan
        next.audio?.setFades(in: plan.fadeIn)
        deck.audio?.setFades(in: nil, out: plan.fadeOut)
        // Also drops any audio that was worked on before the fade was set.
        spare.player.seek(
            to: CMTime(seconds: plan.fadeIn.start, preferredTimescale: 44_100), toleranceBefore: .zero,
            toleranceAfter: .zero)
    }

    /// Hands over to the next song while this one fades out under it.
    private func startCrossfade(_ next: UpcomingSong, plan: CrossfadePlan) {
        guard let api, let asset = next.asset, let item = next.item, let queue = nextQueue,
            queue.current?.id == next.song.id
        else { return }
        interacted()
        cancelItemWork()
        swap(&deck, &spare)
        spare.audio?.setMetering(false)
        fadeEnd = plan.fadeIn.end + 0.3
        upcoming = nil
        recoveryAttempts = 0
        clearPreload()
        self.queue = queue
        begin(next.song, at: plan.fadeIn.start)
        player.play()
        follow(item, asset: asset, song: next.song, api: api)
        removeUnusedStreamFiles()
        updateNowPlaying()
    }

    /// Puts the end of the current song back to normal, for example after a seek.
    private func disarmCrossfade() {
        deck.audio?.setFades()
        upcoming?.plan = nil
    }

    /// Stops the previous song, which has faded out or is no longer wanted.
    private func finishFade() {
        guard fadeEnd != nil else { return }
        fadeEnd = nil
        emptySpare()
        removeUnusedStreamFiles()
    }

    private func emptySpare() {
        spare.player.pause()
        spare.player.replaceCurrentItem(with: nil)
        spare.song = nil
        spare.audio = nil
    }

    private func removeUnusedStreamFiles() {
        guard !streamFiles.isEmpty else { return }
        let assets = [player.currentItem?.asset, spare.player.currentItem?.asset, preloaded?.asset, upcoming?.asset]
        let unused = streamFiles.subtracting(assets.compactMap { ($0 as? AVURLAsset)?.url })
        streamFiles.subtract(unused)
        StreamFiles.remove(unused)
    }

    private func loadPreciseTiming(asset: AVAsset, item: AVPlayerItem, playbackID: UUID) {
        assetTimingTask = Task { [weak self, weak item] in
            do {
                let (duration, precise) = try await asset.load(.duration, .providesPreciseDurationAndTiming)
                guard !Task.isCancelled, precise, let self, let item,
                    self.playbackID == playbackID, self.player.currentItem === item
                else { return }
                self.timeline.updatePreciseDuration(duration.seconds)
                self.refreshTiming(for: item)
                self.tick()
                self.updateNowPlaying()
            } catch { /* Library duration remains available when precise timing cannot load. */  }
        }
    }

    private func loadArtwork(id: String, api: NavidromeAPI, playbackID: UUID) {
        let artwork = artwork
        artworkTask = Task { [weak self] in
            guard let image = await artwork.image(id: id, api: api, size: 600), !Task.isCancelled,
                let self, self.playbackID == playbackID
            else { return }
            self.mediaArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            self.artworkRevision = UUID()
            self.updateNowPlaying()
        }
    }

    private func tick() {
        guard current != nil, let item = player.currentItem, item.status == .readyToPlay else { return }
        refreshTiming(for: item)
        guard timeline.tick(at: item.currentTime().seconds, isPlaying: player.timeControlStatus == .playing) else {
            return
        }
        publishTimeline()
        if !scrobbled, duration > 30, timeline.listeningTime >= min(duration / 2, 240),
            PlaybackSettings.reportsListens, let song = current, let api
        {
            scrobbled = true
            let connected = downloads.connected
            Task { await scrobbles.submit(song.id, api: api, connected: connected) }
        }
        preloadNextIfNeeded()
    }

    /// Gets the next song ready: for a crossfade, or by opening its stream about 20 seconds before this
    /// one ends. The file's details are ready by the time it starts, which removes most of the pause
    /// between streamed tracks.
    private func preloadNextIfNeeded() {
        if let fadeEnd, elapsed >= fadeEnd { finishFade() }
        let crossfade = PlaybackSettings.crossfadeSeconds
        guard wantsPlayback, error == nil, fadeEnd == nil, duration > 0, let api else { return }
        // Once a song is ready it stays so, even after a jump back.
        guard upcoming != nil || duration - elapsed < (crossfade > 0 ? 60 + crossfade : 20) else { return }
        guard let next = nextQueue?.current else {
            if upcoming != nil { clearPreload() }
            return
        }
        // A song repeating itself starts over instead of fading into itself.
        if crossfade > 0, next.id != current?.id {
            prepareCrossfade(into: next, seconds: crossfade, api: api)
            return
        }
        if upcoming != nil { clearPreload() }
        guard next.id != current?.id, next.id != preloadSkippedID, downloads.connected else { return }
        let quality = streamingQuality
        if let preloaded, preloaded.songID == next.id, preloaded.quality == quality.storageValue { return }
        guard downloads.localURL(songID: next.id, instance: api.instance) == nil else {
            preloadSkippedID = next.id
            return
        }
        guard let url = try? api.streamURL(next.id, quality: quality) else { return }
        let asset = AVURLAsset.precise(url)
        preloadTask?.cancel()
        preloaded = (next.id, quality.storageValue, asset)
        preloadTask = Task { _ = try? await asset.load(.isPlayable, .duration) }
        preloadArtwork(for: next, api: api)
    }

    /// Fetches the next song's cover, so the lock screen and mini player show it immediately too.
    private func preloadArtwork(for song: Song, api: NavidromeAPI) {
        guard let cover = song.coverArt else { return }
        Task { [artwork] in _ = await artwork.image(id: cover, api: api, size: 600) }
    }

    private func clearPreload() {
        preloadTask?.cancel()
        preloadTask = nil
        preloaded = nil
        preloadSkippedID = nil
        if let upcoming {
            upcoming.cancel()
            self.upcoming = nil
            deck.audio?.setFades()
            if fadeEnd == nil { emptySpare() }
        }
        removeUnusedStreamFiles()
    }

    /// A stream that broke off reconnects by itself and carries on from the same point once the
    /// connection is back. Local files, and streams that keep failing, show `message` instead.
    private func recover(or message: String) {
        let streaming = (player.currentItem?.asset as? AVURLAsset)?.url.isFileURL == false
        guard streaming, wantsPlayback, current != nil, recoveryAttempts < Self.maximumRecoveryAttempts else {
            fail(message)
            return
        }
        recoveryAttempts += 1
        let attempt = recoveryAttempts
        let playbackID = playbackID
        let position = timeline.elapsed
        buffering = true
        recoveryTask?.cancel()
        recoveryTask = Task { [weak self] in
            // Wait up to a minute for the connection to return, then back off a little more each attempt.
            for _ in 0..<120 {
                guard let self, !Task.isCancelled, self.playbackID == playbackID else { return }
                if self.downloads.connected { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            try? await Task.sleep(for: .seconds(attempt))
            guard let self, !Task.isCancelled, self.playbackID == playbackID else { return }
            self.recoveryTask = nil
            if !self.wantsPlayback {
                // Paused while waiting: drop the broken stream so Play reopens it from here.
                self.player.replaceCurrentItem(with: nil)
                self.buffering = false
                return
            }
            guard self.downloads.connected else {
                self.fail(message)
                return
            }
            self.loadCurrent(startAt: position, recovering: true)
        }
    }

    private func refreshTiming(for item: AVPlayerItem) {
        let oldDuration = timeline.duration
        if item.status == .readyToPlay { timeline.updateAssetDuration(item.duration.seconds) }
        let available = item.status == .readyToPlay && timeline.duration > 0 && error == nil
        if canSeek != available { canSeek = available }
        publishTimeline()
        if timeline.duration != oldDuration { updateNowPlaying() }
    }

    private func publishTimeline() {
        if elapsed != timeline.elapsed { elapsed = timeline.elapsed }
        if duration != timeline.duration { duration = timeline.duration }
    }

    private func fail(_ message: String) {
        wantsPlayback = false
        resumeAfterInterruption = false
        endDuringSeek = false
        if let request = timeline.pendingSeek {
            timeline.completeSeek(request, at: player.currentTime().seconds)
            publishTimeline()
        }
        player.currentItem?.cancelPendingSeeks()
        finishFade()
        player.pause()
        refreshState()
        canSeek = false
        error = message
        updateNowPlaying()
    }

    private func didReachEnd(_ item: AVPlayerItem) {
        guard player.currentItem === item else { return }
        if timeline.pendingSeek != nil {
            endDuringSeek = true
            return
        }
        let end = item.duration.seconds
        let position = item.currentTime().seconds
        // An end notification queued before a backward seek must not skip the current song.
        guard !end.isFinite || end <= 0 || position >= end - 0.25 else { return }
        if wantsPlayback {
            next(automatic: true)
        } else {
            atEnd = true
            tick()
        }
    }

    /// Looks for the current album's moving cover, or stops showing it, after a change in Settings.
    func refreshMotionArtwork() {
        motionArtwork.follow(current, next: queue.upcoming.first)
        updateNowPlaying(force: true)
    }

    private func updateNowPlaying(force: Bool = false) {
        guard let song = current else { return }
        motionArtwork.follow(song, next: queue.upcoming.first)
        let rate: Float =
            timeline.pendingSeek == nil && error == nil && wantsPlayback && player.timeControlStatus == .playing
            ? player.rate : 0
        let state = NowPlayingPublication.State(
            playbackID: playbackID, duration: duration, rate: rate,
            artworkRevision: artworkRevision, seekID: timeline.pendingSeek?.id,
            failed: error != nil)
        guard publication.shouldPublish(state, force: force) else { return }
        // Capture the precise reference time on transport changes rather than the last UI tick.
        // A song that isn't ready has nothing better to offer, and asking would hold up the app until it has opened.
        let item = player.currentItem
        let actualTime = item?.status == .readyToPlay ? item?.currentTime().seconds ?? .nan : .nan
        let position = timeline.pendingSeek == nil && actualTime.isFinite ? max(0, actualTime) : elapsed
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artistName,
            MPMediaItemPropertyAlbumTitle: song.album ?? "", MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: duration > 0 ? min(duration, position) : position,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let mediaArtwork { info[MPMediaItemPropertyArtwork] = mediaArtwork }
        info.merge(motionArtwork.nowPlayingInfo) { $1 }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    deinit {
        for deck in [deck, spare] {
            if let periodic = deck.periodic { deck.player.removeTimeObserver(periodic) }
        }
        notifications.forEach { NotificationCenter.default.removeObserver($0) }
        artworkTask?.cancel()
        assetTimingTask?.cancel()
        preloadTask?.cancel()
        recoveryTask?.cancel()
    }
}
