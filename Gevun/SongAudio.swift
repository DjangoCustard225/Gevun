import AVFoundation
import MediaToolbox
import os
import GevunCore

/// Works on a playing song's samples: fades them for crossfades, raises quiet songs for ReplayGain
/// and feeds the visualizer. Audio arrives on Core Audio's thread through a processing tap, a little
/// ahead of what's heard. Everything that changes is behind `state`'s lock.
final class SongAudio: @unchecked Sendable {
    private struct State {
        var mix = SongMix()
        var rate = 0.0
        var metering = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let meter: AudioLevelMeter

    init(meter: AudioLevelMeter) { self.meter = meter }

    /// Whether this is the song the visualizer follows.
    func setMetering(_ metering: Bool) { state.withLock { $0.metering = metering } }
    func setGain(_ gain: Float) { state.withLock { $0.mix.gain = gain } }
    func setFades(in fadeIn: SongMix.Fade? = nil, out fadeOut: SongMix.Fade? = nil) {
        state.withLock {
            $0.mix.fadeIn = fadeIn
            $0.mix.fadeOut = fadeOut
        }
    }

    /// Starts working on `item`'s audio once its track has loaded, which doesn't interrupt playback.
    /// Returns false when the song has no audio track to work on.
    @MainActor @discardableResult
    func attach(to item: AVPlayerItem, asset: AVAsset) async -> Bool {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let tap = makeTap() else {
            return false
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        item.audioMix = mix
        return true
    }

    private func makeTap() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(self).toOpaque()),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<SongAudio>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                let rate = format.pointee.mSampleRate
                let audio = Unmanaged<SongAudio>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                audio.state.withLock { $0.rate = rate }
            },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                var range = CMTimeRange()
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, &range, framesOut) == noErr
                else { return }
                let audio = Unmanaged<SongAudio>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                audio.process(
                    UnsafeMutableAudioBufferListPointer(buffers), frames: Int(framesOut.pointee),
                    at: range.start.seconds)
            })
        var tap: MTAudioProcessingTap?
        guard
            MTAudioProcessingTapCreate(
                kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr
        else { return nil }
        return tap
    }

    /// The player hands the tap 32-bit float channels, one buffer per channel.
    private func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, at time: Double) {
        let channels = buffers.compactMap { buffer -> UnsafeMutableBufferPointer<Float>? in
            guard let data = buffer.mData else { return nil }
            let count = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            return UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count)
        }
        let metering = state.withLockUnchecked { state in
            state.mix.process(channels, at: time, rate: state.rate)
            return state.metering
        }
        if metering { meter.consume(channels) }
    }
}
