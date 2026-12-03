import AVFoundation
import Accelerate
import MediaToolbox
import os

/// Measures the playing audio in five frequency bands, from bass to treble, for the visualizer.
/// Audio arrives on Core Audio's thread through a processing tap; views read the latest levels.
/// Everything that changes is behind `state`'s lock, and the FFT setup is only used inside it.
final class AudioLevelMeter: @unchecked Sendable {
    static let bands = 5
    private static let size = 1024
    /// FFT bins at the edges of each band, spaced evenly in pitch (about 90 Hz to 10 kHz at 44.1 kHz).
    private static let edges = [2, 5, 12, 30, 80, 232]

    private struct State {
        var levels = [Float](repeating: 0, count: AudioLevelMeter.bands)
        /// A slowly falling peak per band, so quiet and loud songs both fill the bars.
        var peaks = [Float](repeating: 1e-6, count: AudioLevelMeter.bands)
        var samples = [Float](repeating: 0, count: AudioLevelMeter.size)
        var filled = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let fft = vDSP.FFT(log2n: 10, radix: .radix2, ofType: DSPSplitComplex.self)
    private let window = vDSP.window(
        ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)

    /// The latest level of each band, from 0 to 1.
    var levels: [Float] { state.withLock { $0.levels } }

    /// Lets the bars fall back to rest, for example after the audio is replaced.
    func reset() {
        state.withLock { $0.levels = [Float](repeating: 0, count: Self.bands) }
    }

    /// An audio mix that feeds `track`'s audio to the meter without changing what's heard.
    func audioMix(for track: AVAssetTrack) -> AVAudioMix? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(self).toOpaque()),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<AudioLevelMeter>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: nil, unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr
                else { return }
                let meter = Unmanaged<AudioLevelMeter>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
                    .takeUnretainedValue()
                meter.consume(UnsafeMutableAudioBufferListPointer(buffers), frames: Int(framesOut.pointee))
            })
        var tap: MTAudioProcessingTap?
        guard
            MTAudioProcessingTapCreate(
                kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
                == noErr, let tap
        else { return nil }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }

    /// Mixes the channels to mono and analyses each full block of samples. The player hands the
    /// tap 32-bit float channels, one buffer per channel.
    private func consume(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        let channels = buffers.compactMap { buffer -> UnsafeBufferPointer<Float>? in
            guard let data = buffer.mData else { return nil }
            let count = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            return UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count)
        }
        guard let first = channels.first, !first.isEmpty else { return }
        state.withLockUnchecked { state in
            for frame in 0..<first.count {
                var sum: Float = 0
                for channel in channels where frame < channel.count { sum += channel[frame] }
                state.samples[state.filled] = sum / Float(channels.count)
                state.filled += 1
                if state.filled == Self.size {
                    analyse(&state)
                    state.filled = 0
                }
            }
        }
    }

    private func analyse(_ state: inout State) {
        guard let fft else { return }
        let windowed = vDSP.multiply(state.samples, window)
        var real = [Float](repeating: 0, count: Self.size / 2)
        var imaginary = [Float](repeating: 0, count: Self.size / 2)
        var power = [Float](repeating: 0, count: Self.size / 2)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                windowed.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: Self.size / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(Self.size / 2))
                    }
                }
                fft.forward(input: split, output: &split)
                vDSP.squareMagnitudes(split, result: &power)
            }
        }
        for band in 0..<Self.bands {
            let range = Self.edges[band]..<Self.edges[band + 1]
            let energy = power[range].reduce(0, +) / Float(range.count)
            // Loudness is heard on a log scale, so compare in decibels against the band's recent peak.
            let decibels = 10 * log10(max(energy, 1e-12))
            // The peak falls about 15 dB a second, so a band that goes quiet still moves soon after.
            state.peaks[band] = max(decibels, state.peaks[band] - 0.35)
            // An 18 dB window with a curve keeps quiet moments low and lets beats reach the top.
            let level = max(0, min(1, 1 - (state.peaks[band] - decibels) / 18))
            // The view eases between readings, so the raw level is kept here.
            state.levels[band] = pow(level, 1.6)
        }
    }
}
