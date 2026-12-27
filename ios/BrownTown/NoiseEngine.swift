import AVFoundation
import BrownTownCore
import os

/// Settings shared between the main, microphone and audio threads.
private struct Controls {
    var isOn = false
    /// Goes up each time the engine starts, so the fade begins from silence.
    var run = 0
    var tone = Tone.standard
    /// Where "Match the room" wants the level, in dB. Unused in steady mode.
    var target = RoomFollower.startLevel
}

/// How loud to play, and whether to follow the room.
enum NoiseMode: Equatable {
    /// In dB below full level.
    case steady(level: Float)
    case matchRoom

    var isListening: Bool { self == .matchRoom }
}

/// Owns the audio graph. Call it from the main thread.
final class NoiseEngine {
    struct RoomReading: Equatable {
        var target = RoomFollower.startLevel
        var isLearning = true
        var isDeaf = false
    }

    enum Failure: LocalizedError {
        case noMicrophone
        var errorDescription: String? { "No microphone is available." }
    }

    static let fadeSeconds = 0.6

    /// Called on a background thread, only when the reading changes.
    var onRoomReading: (@Sendable (RoomReading) -> Void)?

    /// What's playing, for the screen to draw.
    let sound = SoundWindow()

    private let controls = OSAllocatedUnfairLock(initialState: Controls())
    private let follower = OSAllocatedUnfairLock(initialState: RoomFollower())
    private var engine: AVAudioEngine?
    private var mode = NoiseMode.steady(level: 0)

    var isRunning: Bool { engine?.isRunning ?? false }

    static func requestMicrophone() async -> Bool {
        #if DEBUG
        if DemoRoom.isOn { return true }
        #endif
        return await AVAudioApplication.requestRecordPermission()
    }

    /// Call after setting up the audio session, which decides the microphone's format.
    func start(_ mode: NoiseMode) throws {
        if !isRunning || mode != self.mode {
            discard()
            forgetRoom() // A new run starts quiet, whatever we heard before.
            let engine = AVAudioEngine()
            connectNoise(to: engine, mode: mode)
            if mode.isListening { try connectMicrophone(to: engine) }
            controls.withLock { $0.run += 1 }
            try engine.start()
            self.engine = engine
            self.mode = mode
        }
        controls.withLock { $0.isOn = true }
    }

    func fadeOut() {
        controls.withLock { $0.isOn = false }
    }

    func pause() {
        fadeOut()
        discard()
    }

    func setTone(_ tone: Float) {
        controls.withLock { $0.tone = tone }
        ownSoundChanged()
    }

    /// The phone's volume, the output or the tone changed, so what the microphone hears of us did too.
    func ownSoundChanged() {
        follower.withLock { $0.relearn() }
    }

    /// Learn the room again next time, rather than compare with an old one.
    func forgetRoom() {
        follower.withLock { $0 = RoomFollower() }
        controls.withLock { $0.target = RoomFollower.startLevel }
        onRoomReading?(RoomReading())
    }

    func discard() {
        engine?.stop()
        engine = nil
    }

    // MARK: - Playing

    private func connectNoise(to engine: AVAudioEngine, mode: NoiseMode) {
        // The mixer converts to whatever rate the current output uses.
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let source = Self.makeSource(format: format, controls: controls, sound: sound, mode: mode)
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
    }

    private static func makeSource(
        format: AVAudioFormat,
        controls: OSAllocatedUnfairLock<Controls>,
        sound: SoundWindow,
        mode: NoiseMode
    ) -> AVAudioSourceNode {
        let rate = format.sampleRate
        let listening = mode.isListening
        // Separate noise in each ear sounds wide on headphones.
        var left = BrownNoiseGenerator(sampleRate: rate, seed: .random(in: 1 ... .max))
        var right = BrownNoiseGenerator(sampleRate: rate, seed: .random(in: 1 ... .max))
        var leftGaps = GapFilter(sampleRate: rate)
        var rightGaps = GapFilter(sampleRate: rate)
        var curve = GentleCurve(level: RoomFollower.startLevel)
        var volume = linearGain(decibels: RoomFollower.startLevel)
        if case .steady(let level) = mode { volume = linearGain(decibels: level) }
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
            guard frameCount > 0, buffers.count == 2,
                  let leftOut = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let rightOut = buffers[1].mData?.assumingMemoryBound(to: Float.self)
            else { return noErr }

            // Follow the curve once per buffer, in a straight line between points.
            var step: Float = 0
            if listening {
                let level = curve.advance(towards: current.target, seconds: Double(frameCount) / rate)
                step = (linearGain(decibels: level) - volume) / Float(frameCount)
            }
            for frame in 0 ..< Int(frameCount) {
                var l = left.next()
                var r = right.next()
                sound.add(l, r)
                if listening {
                    l = leftGaps.process(l)
                    r = rightGaps.process(r)
                    volume += step
                }
                let gain = fade.next(on: current.isOn) * volume
                leftOut[frame] = l * gain
                rightOut[frame] = r * gain
            }
            sound.publish()
            return noErr
        }
    }

    // MARK: - Listening

    private func connectMicrophone(to engine: AVAudioEngine) throws {
        #if DEBUG
        if DemoRoom.isOn {
            let format = engine.mainMixerNode.outputFormat(forBus: 0)
            let demo = DemoRoom(format: format)
            let listener = makeListener(sampleRate: format.sampleRate)
            engine.mainMixerNode.installTap(onBus: 0, bufferSize: 4_800, format: format) { buffer, _ in
                demo.hear(buffer).withUnsafeBufferPointer(listener)
            }
            return
        }
        #endif
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // Installing a tap with an empty format would crash.
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noMicrophone }
        let listener = makeListener(sampleRate: format.sampleRate)
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { buffer, _ in
            guard let samples = buffer.floatChannelData?[0] else { return }
            listener(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
        }
    }

    /// Turns microphone samples into a target level. The samples go no further.
    private func makeListener(sampleRate: Double) -> (UnsafeBufferPointer<Float>) -> Void {
        var meter = RoomMeter(sampleRate: sampleRate)
        var last: RoomReading?
        return { [controls, follower, onRoomReading] samples in
            let room = meter.process(samples)
            let seconds = Double(samples.count) / sampleRate
            let reading = follower.withLock {
                RoomReading(
                    target: $0.update(room: room, seconds: seconds),
                    isLearning: $0.isLearning,
                    isDeaf: $0.isDeaf
                )
            }
            controls.withLock { $0.target = reading.target }
            if reading != last {
                last = reading
                onRoomReading?(reading)
            }
        }
    }
}
