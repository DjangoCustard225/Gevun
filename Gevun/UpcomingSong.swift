import AVFoundation
import Accelerate
import GevunCore

/// The song after the current one, made ready to fade in.
@MainActor
final class UpcomingSong {
    let song: Song
    let quality: DownloadQuality
    let seconds: Double
    /// Saves the stream to a file. Cancelled when it's taking too long to finish in time.
    var fetching: Task<URL?, Never>?
    var preparing: Task<Void, Never>?
    var asset: AVURLAsset?
    /// Set once the song could start at any moment.
    var item: AVPlayerItem?
    var audio: SongAudio?
    var duration = 0.0
    /// Where its first sound is.
    var intro = 0.0
    /// How the song before it ends.
    var ending = SongEnding()
    /// The crossfade both songs are set up for, shortly before it begins.
    var plan: CrossfadePlan?

    init(song: Song, quality: DownloadQuality, seconds: Double) {
        self.song = song
        self.quality = quality
        self.seconds = seconds
    }

    func cancel() {
        fetching?.cancel()
        preparing?.cancel()
    }
}

/// Saves a stream to a temporary file shortly before it plays, so a crossfade can be fitted to the music
/// and never waits on the server. The song then plays from that file, so nothing is transferred twice.
enum StreamFiles {
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "UpNext", isDirectory: true)
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: SameOriginRedirects(), delegateQueue: nil)
    }()

    /// Nil when the server didn't send a whole song that iOS can play.
    static func fetch(_ song: Song, quality: DownloadQuality, api: NavidromeAPI) async -> URL? {
        guard let url = try? api.streamURL(song.id, quality: quality, whole: true),
            let (download, response) = try? await session.download(from: url)
        else { return nil }
        let manager = FileManager.default
        defer { try? manager.removeItem(at: download) }
        guard let handle = try? FileHandle(forReadingFrom: download) else { return nil }
        let prefix = (try? handle.read(upToCount: 4096)) ?? Data()
        try? handle.close()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard !prefix.isEmpty, DownloadLibrary.responseError(status: status, prefix: prefix) == nil else { return nil }
        let name =
            UUID().uuidString + "." + DownloadValidation.fileExtension(of: song, quality: quality, prefix: prefix)
        let file = folder.appendingPathComponent(name)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? manager.moveItem(at: download, to: file)) != nil else { return nil }
        let (playable, duration) =
            (try? await AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                .load(.isPlayable, .duration)) ?? (false, .zero)
        let expected = Double(song.duration ?? 0)
        guard !Task.isCancelled, playable, duration.seconds > 0,
            duration.seconds + max(3, expected * 0.02) >= expected
        else {
            try? manager.removeItem(at: file)
            return nil
        }
        return file
    }

    static func remove(_ files: some Sequence<URL>) {
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    /// Deletes files left by an earlier launch.
    static func removeAll() { try? FileManager.default.removeItem(at: folder) }
}

/// Measures how loud songs are at their start and end, to time crossfades.
enum SongLoudness {
    private static let window = 0.05

    /// Loudness every 50 ms over `seconds` of the file, in decibels, with where it begins. It's measured
    /// from the start, or with `atEnd` up to the end, leaving out the last `skipping` seconds.
    private static func levels(of url: URL, seconds: Double, atEnd: Bool, skipping: Double = 0)
        -> (decibels: [Float], first: Double)?
    {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let rate = file.processingFormat.sampleRate
        let window = max(1, Int(rate * Self.window))
        let available = atEnd ? max(0, file.length - AVAudioFramePosition(skipping * rate)) : file.length
        let span = min(available, AVAudioFramePosition(seconds * rate))
        let first = atEnd ? available - span : 0
        file.framePosition = first
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(window * 64))
        else { return nil }
        var decibels: [Float] = []
        var remaining = span
        while remaining > 0, !Task.isCancelled {
            let wanted = AVAudioFrameCount(min(remaining, AVAudioFramePosition(buffer.frameCapacity)))
            guard (try? file.read(into: buffer, frameCount: wanted)) != nil, buffer.frameLength > 0,
                let data = buffer.floatChannelData
            else { break }
            remaining -= AVAudioFramePosition(buffer.frameLength)
            let channels = Int(buffer.format.channelCount)
            for start in stride(from: 0, to: Int(buffer.frameLength) - window + 1, by: window) {
                var power: Float = 0
                for channel in 0..<channels {
                    var meanSquare: Float = 0
                    vDSP_measqv(data[channel] + start, 1, &meanSquare, vDSP_Length(window))
                    power += meanSquare
                }
                decibels.append(10 * log10(power / Float(channels) + 1e-12))
            }
        }
        return (decibels, Double(first) / rate)
    }

    /// Measures how a song ends, looking back through up to 10 minutes of silence at its end.
    static func ending(of url: URL) -> SongEnding {
        var skipping = 0.0
        while skipping <= 600,
            let (decibels, first) = levels(of: url, seconds: 30, atEnd: true, skipping: skipping), !decibels.isEmpty
        {
            if let ending = SongEnding(decibels: decibels, first: first, window: window) { return ending }
            if first == 0 { break }
            skipping += 30
        }
        return SongEnding()
    }

    /// Just before a song's first sound, skipping up to 6 seconds of silence.
    static func intro(of url: URL) -> Double {
        levels(of: url, seconds: 6, atEnd: false).map { SongEnding.intro(decibels: $0.decibels, window: window) } ?? 0
    }
}
