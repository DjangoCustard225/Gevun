import Foundation

/// Raises and fades one song's samples as they play. In a crossfade the treble crosses with
/// equal-power curves, which keep the loudness steady; the bass is handed over in a short swap
/// halfway through, so the two basslines and kick drums never play at once and the songs blend
/// instead of piling up.
public struct SongMix: Sendable {
    /// A stretch of the song, in seconds from its start.
    public struct Fade: Equatable, Sendable {
        public var start: Double
        public var duration: Double
        public init(start: Double, duration: Double) {
            self.start = start
            self.duration = duration
        }
        public var end: Double { start + duration }
    }

    public var fadeIn: Fade?
    public var fadeOut: Fade?
    /// Multiplies the samples; a change glides over the next buffer.
    public var gain: Float
    private var lastGain: Float
    /// Splits off the bass during a fade, one filter per channel.
    private var lows: [LowPass] = []

    public init(gain: Float = 1) {
        self.gain = gain
        lastGain = gain
    }

    /// Changes the samples in place; `time` is where in the song they begin. Channels are separate.
    public mutating func process(_ channels: [UnsafeMutableBufferPointer<Float>], at time: Double, rate: Double) {
        guard let frames = channels.map(\.count).min(), frames > 0, rate > 0 else { return }
        applyGain(channels, frames: frames)
        let end = time + Double(frames) / rate
        let fadingIn = fadeIn.map { time < $0.end } ?? false
        let fadingOut = fadeOut.map { end > $0.start } ?? false
        guard time.isFinite, fadingIn || fadingOut else {
            if !lows.isEmpty { lows = [] }
            return
        }
        if lows.count != channels.count { lows = channels.map { _ in LowPass(cutoff: 180, rate: rate) } }
        for frame in 0..<frames {
            let now = time + Double(frame) / rate
            var treble: Float = 1
            var bass: Float = 1
            if fadingIn, let fadeIn {
                let level = Self.levels(progress: (now - fadeIn.start) / fadeIn.duration, duration: fadeIn.duration)
                treble *= level.treble.rising
                bass *= level.bass.rising
            }
            if fadingOut, let fadeOut {
                let level = Self.levels(progress: (now - fadeOut.start) / fadeOut.duration, duration: fadeOut.duration)
                treble *= level.treble.falling
                bass *= level.bass.falling
            }
            for channel in channels.indices {
                let sample = channels[channel][frame]
                let low = lows[channel].process(sample)
                channels[channel][frame] = (sample - low) * treble + low * bass
            }
        }
    }

    private mutating func applyGain(_ channels: [UnsafeMutableBufferPointer<Float>], frames: Int) {
        let from = lastGain
        lastGain = gain
        guard gain != 1 || from != 1 else { return }
        let step = (gain - from) / Float(frames)
        let limits = max(gain, from) > 1
        for channel in channels {
            for frame in 0..<frames {
                let sample = channel[frame] * (from + step * Float(frame))
                // Tags without a peak can raise a song past full scale.
                channel[frame] = limits ? Self.limit(sample) : sample
            }
        }
    }

    typealias Level = (rising: Float, falling: Float)

    /// How loud each song is at a point in the crossfade, from 0 to 1.
    static func levels(progress: Double, duration: Double) -> (treble: Level, bass: Level) {
        let progress = min(1, max(0, progress))
        // The swap takes a fifth of the fade, at least 0.3 s so it never thumps.
        let swap = min(0.5, max(0.2, 0.3 / max(duration, 0.001)))
        let t = min(1, max(0, (progress - 0.5) / swap + 0.5))
        let s = t * t * (3 - 2 * t)
        return (
            (Float(sin(progress * .pi / 2)), Float(cos(progress * .pi / 2))),
            (Float(sin(s * .pi / 2)), Float(cos(s * .pi / 2)))
        )
    }

    /// Rounds off peaks instead of letting them clip.
    static func limit(_ x: Float) -> Float {
        let size = abs(x)
        guard size > 0.95 else { return x }
        let y = 0.95 + 0.05 * tanh((size - 0.95) / 0.05)
        return x < 0 ? -y : y
    }
}

/// A two-pole low-pass filter (Butterworth), used to split the bass from the rest.
struct LowPass: Sendable {
    private let b0: Double, b1: Double, a1: Double, a2: Double
    private var z1 = 0.0, z2 = 0.0

    init(cutoff: Double, rate: Double) {
        let w = 2 * Double.pi * cutoff / rate
        let alpha = sin(w) / 2.0.squareRoot()  // Q = 1/√2
        let a0 = 1 + alpha
        b0 = (1 - cos(w)) / 2 / a0
        b1 = (1 - cos(w)) / a0
        a1 = -2 * cos(w) / a0
        a2 = (1 - alpha) / a0
    }

    mutating func process(_ sample: Float) -> Float {
        let x = Double(sample)
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b0 * x - a2 * y
        return Float(y)
    }
}

/// Where two songs should overlap.
public struct CrossfadePlan: Equatable, Sendable {
    /// The shortest fade worth making.
    public static let shortest = 0.5
    public let fadeOut: SongMix.Fade
    public let fadeIn: SongMix.Fade

    /// Fits a crossfade of up to `seconds` to the music. It ends where the first song has gone quiet and
    /// starts the next at its first sound, and never takes more than half of either song.
    /// - Parameters:
    ///   - ending: How the first song ends, when it has been measured.
    ///   - intro: Where the next song's first sound is.
    ///   - earliest: The first moment the fade can still begin. Later than planned, it's shortened.
    /// Nil when there's no room for a fade.
    public init?(
        seconds: Double, duration: Double, ending: SongEnding = SongEnding(), nextDuration: Double, intro: Double = 0,
        earliest: Double = 0
    ) {
        guard seconds > 0, duration > 0, nextDuration > intro else { return nil }
        // Once a song has faded well down, the next one comes in over what's left of it.
        let end = min(duration, ending.audible ?? duration, ending.faded.map { $0 + seconds } ?? .infinity)
        var length = min(seconds, end / 2, (nextDuration - intro) / 2)
        let start = max(earliest, end - length)
        length = end - start
        guard length >= Self.shortest else { return nil }
        fadeOut = SongMix.Fade(start: start, duration: length)
        fadeIn = SongMix.Fade(start: intro, duration: length)
    }
}

/// How a song ends, in seconds from its start.
public struct SongEnding: Equatable, Sendable {
    /// Just after the song's last sound; nil when its ending is silent throughout.
    public var audible: Double?
    /// Where its fade-out or final decay has dropped 18 dB below the loudest part of the ending, if the
    /// song keeps sounding after that for at most 20 seconds.
    public var faded: Double?
    public init(audible: Double? = nil, faded: Double? = nil) {
        self.audible = audible
        self.faded = faded
    }

    /// Finds the last sound and the end of the fade-out in one stretch of loudness, in decibels measured
    /// every `window` seconds from `first`. Nil when it's silent throughout.
    public init?(decibels: [Float], first: Double, window: Double) {
        // The loudness averaged over a second around each moment.
        var sums = [0.0]
        for level in decibels { sums.append(sums[sums.count - 1] + pow(10, Double(level) / 10)) }
        let smooth = decibels.indices.map { index -> Float in
            let low = max(0, index - 10)
            let high = min(decibels.count, index + 11)
            return Float(10 * log10((sums[high] - sums[low]) / Double(high - low) + 1e-12))
        }
        guard let loudest = smooth.max(), loudest > -70,
            let audible = decibels.lastIndex(where: { $0 > max(-60, loudest - 50) })
        else { return nil }
        self.init(audible: first + Double(audible + 1) * window)
        if let faded = smooth.lastIndex(where: { $0 >= loudest - 18 }), faded < audible, audible - faded <= 400 {
            self.faded = first + Double(faded + 1) * window
        }
    }

    /// Just before a song's first sound, from the loudness of its first seconds.
    public static func intro(decibels: [Float], window: Double) -> Double {
        guard let sound = decibels.firstIndex(where: { $0 > -55 }) else { return 0 }
        return Double(max(0, sound - 1)) * window
    }
}
