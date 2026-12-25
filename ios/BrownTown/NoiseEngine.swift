import AVFoundation
import BrownTownCore
import os

/// Settings shared between the main thread and the audio thread.
private struct Controls {
    var isOn = false
    /// Goes up each time the engine starts, so the fade begins from silence.
    var run = 0
    var tone = Tone.standard
}

/// Owns the audio graph. Call it from the main thread.
final class NoiseEngine {
    static let fadeSeconds = 0.6

    private let controls = OSAllocatedUnfairLock(initialState: Controls())
    private var engine = AVAudioEngine()

    var graph: AVAudioEngine { engine }

    init() {
        connect()
    }

    func start() throws {
        if !engine.isRunning {
            controls.withLock { $0.run += 1 }
            try engine.start()
        }
        controls.withLock { $0.isOn = true }
    }

    func fadeOut() {
        controls.withLock { $0.isOn = false }
    }

    func pause() {
        controls.withLock { $0.isOn = false }
        engine.pause()
    }

    func setTone(_ tone: Float) {
        controls.withLock { $0.tone = tone }
    }

    /// iOS throws away every audio object when its media service restarts.
    func rebuild() {
        engine = AVAudioEngine()
        connect()
    }

    private func connect() {
        // The mixer converts to whatever rate the current output uses.
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let source = Self.makeSource(format: format, controls: controls)
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        engine.prepare()
    }

    private static func makeSource(
        format: AVAudioFormat,
        controls: OSAllocatedUnfairLock<Controls>
    ) -> AVAudioSourceNode {
        let rate = format.sampleRate
        // Separate noise in each ear sounds wide on headphones.
        var left = BrownNoiseGenerator(sampleRate: rate, seed: .random(in: 1 ... .max))
        var right = BrownNoiseGenerator(sampleRate: rate, seed: .random(in: 1 ... .max))
        var fade = Fade(sampleRate: rate, seconds: fadeSeconds)
        var current = Controls()

        return AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
            // Never wait on the audio thread: if the lock is busy, keep the old settings.
            if let latest = controls.withLockIfAvailable({ $0 }) {
                if latest.tone != current.tone {
                    left.setTone(latest.tone)
                    right.setTone(latest.tone)
                }
                if latest.run != current.run {
                    fade = Fade(sampleRate: rate, seconds: fadeSeconds)
                }
                current = latest
            }
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count == 2,
                  let leftOut = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let rightOut = buffers[1].mData?.assumingMemoryBound(to: Float.self)
            else { return noErr }

            for frame in 0 ..< Int(frameCount) {
                let gain = fade.next(on: current.isOn)
                leftOut[frame] = left.next() * gain
                rightOut[frame] = right.next() * gain
            }
            return noErr
        }
    }
}
