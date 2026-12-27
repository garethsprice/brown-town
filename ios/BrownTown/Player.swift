import AVFoundation
import BrownTownCore
import MediaPlayer
import UIKit

/// Plays until told to stop, and keeps the lock screen and Siri in step.
@MainActor
final class Player: ObservableObject {
    static let shared = Player()

    @Published private(set) var isPlaying = false
    /// Interrupted or retrying, and due to carry on by itself. Stop cancels it.
    @Published private(set) var isWaiting = false
    @Published private(set) var phrase = Player.ready
    @Published private(set) var errorMessage: String?
    @Published var tone: Float {
        didSet {
            UserDefaults.standard.set(tone, forKey: Self.toneKey)
            noise.setTone(tone)
        }
    }

    /// The setting. `isListening` says whether the microphone is really in use.
    @Published private(set) var matchesRoom: Bool
    @Published private(set) var isListening = false
    /// Whether Match the room has ever been on. After that it needs no explaining.
    @Published private(set) var knowsRoom: Bool
    @Published private var room = NoiseEngine.RoomReading()
    @Published private var roomNotice: String?

    private static let ready = "Tap the sun to drift off."
    private static let toneKey = "tone"
    private static let noMicrophone =
        "Can't use the microphone right now, so the volume is staying steady."
    static let roomExplained = "Uses the microphone to play louder when the room gets louder. Nothing is recorded."
    private static let roomKey = "matchesRoom"
    private static let knowsRoomKey = "knowsRoom"
    private let noise = NoiseEngine()
    private var resumeAfterInterruption = false
    private var transition: Task<Void, Never>?
    private var volumeWatch: NSKeyValueObservation?

    private init() {
        UserDefaults.standard.register(defaults: [Self.toneKey: Tone.standard])
        tone = UserDefaults.standard.float(forKey: Self.toneKey)
        matchesRoom = UserDefaults.standard.bool(forKey: Self.roomKey)
        knowsRoom = UserDefaults.standard.bool(forKey: Self.knowsRoomKey) || UserDefaults.standard.bool(forKey: Self.roomKey)
        noise.setTone(tone)
        noise.onRoomReading = { [weak self] reading in
            Task { @MainActor in
                guard let self else { return }
                self.room = reading
                if reading.isDeaf, self.isListening, self.isPlaying { self.giveUpListening() }
            }
        }
        setUpRemoteCommands()
        observeAudioSession()
        volumeWatch = AVAudioSession.sharedInstance().observe(\.outputVolume) { [noise] _, _ in
            noise.ownSoundChanged()
        }
    }

    func toggle() {
        isPlaying || isWaiting ? stop() : play()
    }

    func play() {
        guard !isPlaying else { return }
        room = NoiseEngine.RoomReading()
        do {
            try startAudio()
            phrase = LaunchPhrases.random()
        } catch {
            // A failed start is always shown, never a silent "playing" screen.
            errorMessage = "Couldn't start the noise. \(error.localizedDescription)"
            isWaiting = resumeAfterInterruption // A call may still be going on.
        }
        updateNowPlaying()
    }

    func stop() {
        resumeAfterInterruption = false
        errorMessage = nil
        if isWaiting { phrase = Self.ready }
        isWaiting = false
        transition?.cancel() // A retry may be waiting.
        guard isPlaying else { return }
        isPlaying = false
        noise.fadeOut()
        updateNowPlaying()
        transition = Task { [weak self] in
            try? await Task.sleep(for: .seconds(NoiseEngine.fadeSeconds + 0.1))
            guard !Task.isCancelled else { return }
            self?.silence()
        }
    }

    // MARK: - Matching the room

    /// How far the room has turned us up, 0 to 1.
    var swell: Double {
        isListening ? Double(min(max(1 - room.target / RoomFollower.startLevel, 0), 1)) : 0
    }

    var sound: SoundWindow { noise.sound }

    /// One short line, or nothing.
    var roomStatus: String {
        if let roomNotice { return roomNotice }
        guard matchesRoom else { return knowsRoom ? "" : Self.roomExplained }
        guard isListening else { return "Starts listening when you press play." }
        if room.isLearning { return "Learning how your room sounds…" }
        let change = Int((room.target - RoomFollower.startLevel).rounded())
        if change > 0 { return "Room got louder. Playing \(change) dB louder." }
        if change < 0 { return "Room got quieter. Playing \(-change) dB softer." }
        return "Listening. Set your volume now."
    }

    func setMatchesRoom(_ on: Bool) {
        guard on else { return applyMatchesRoom(false, notice: nil) }
        Task {
            if await NoiseEngine.requestMicrophone() {
                applyMatchesRoom(true, notice: nil)
            } else {
                applyMatchesRoom(false, notice: "To use this, allow the microphone in Settings > Brown Town.")
            }
        }
    }

    private func applyMatchesRoom(_ on: Bool, notice: String?) {
        roomNotice = notice
        if on {
            knowsRoom = true
            UserDefaults.standard.set(true, forKey: Self.knowsRoomKey)
        }
        guard on != matchesRoom else { return }
        matchesRoom = on
        UserDefaults.standard.set(on, forKey: Self.roomKey)
        guard isPlaying else { return }
        // Fade out, swap the audio setup, fade back in.
        transition?.cancel()
        noise.fadeOut()
        transition = Task { [weak self] in
            try? await Task.sleep(for: .seconds(NoiseEngine.fadeSeconds + 0.1))
            guard !Task.isCancelled, let self, self.isPlaying else { return }
            self.noise.pause()
            self.restart()
        }
    }

    private func startAudio() throws {
        transition?.cancel()
        roomNotice = nil
        isListening = false
        if matchesRoom {
            do {
                try startListening()
                isListening = true
            } catch {
                // Sleep comes first: without a microphone, play at a steady level.
                roomNotice = Self.noMicrophone
            }
        }
        if !isListening { try startSteady(level: matchesRoom ? fallbackLevel : RoomFollower.loudest) }
        isPlaying = true
        isWaiting = false
        errorMessage = nil
    }

    /// Without the microphone, never louder than what they were hearing.
    private var fallbackLevel: Float { min(room.target, RoomFollower.startLevel) }

    /// The microphone runs but delivers nothing, so stop relying on it.
    private func giveUpListening() {
        isListening = false
        do {
            try startSteady(level: fallbackLevel)
            roomNotice = Self.noMicrophone
        } catch {
            restart()
        }
    }

    private func startSteady(level: Float) throws {
        let session = AVAudioSession.sharedInstance()
        // .playback carries on with the screen locked and the silent switch on.
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        try noise.start(.steady(level: level))
    }

    private func startListening() throws {
        let session = AVAudioSession.sharedInstance()
        // .measurement stops iOS evening out the microphone's level. A2DP keeps
        // Bluetooth headphones in high quality, with the phone's own microphone.
        try session.setCategory(
            .playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP]
        )
        try session.setActive(true)
        if let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try? session.setPreferredInput(builtIn)
        }
        try noise.start(.matchRoom)
    }

    /// Ends playback, and lets go of the microphone if we had it.
    private func silence() {
        noise.pause()
        guard isListening else { return }
        isListening = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    /// Stops at once, with no fade.
    private func halt() {
        transition?.cancel()
        silence()
        isPlaying = false
        isWaiting = false
        updateNowPlaying()
    }

    /// Carries on after something else stopped the sound. The system may need a
    /// moment first, so it tries a few times before giving up.
    private func restart(retryDelays: [Double] = [1, 2, 4, 8, 10]) {
        do {
            try startAudio()
        } catch {
            halt()
            errorMessage = "The noise stopped. \(error.localizedDescription)"
            if let delay = retryDelays.first {
                isWaiting = true
                retry(after: delay, then: Array(retryDelays.dropFirst()))
            }
        }
        updateNowPlaying()
    }

    private func retry(after delay: Double, then later: [Double]) {
        // Without this, iOS can suspend a silent app before the retry.
        let time = UIApplication.shared.beginBackgroundTask()
        transition = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { self?.restart(retryDelays: later) }
            UIApplication.shared.endBackgroundTask(time)
        }
    }

    // MARK: - Calls, alarms and headphones

    private func observeAudioSession() {
        observe(AVAudioSession.interruptionNotification) { player, info in
            player.handleInterruption(info)
        }
        observe(AVAudioSession.routeChangeNotification) { player, info in
            let reason = info[AVAudioSessionRouteChangeReasonKey] as? UInt
            // Headphones came out: don't play to the whole cabin, even for a fade.
            if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                player.resumeAfterInterruption = false
                if player.isWaiting { player.phrase = Player.ready }
                player.halt()
            } else {
                player.noise.ownSoundChanged()
            }
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { player, _ in
            let wasPlaying = player.isPlaying
            player.noise.discard()
            player.isPlaying = false
            if wasPlaying { player.restart() }
        }
        observe(.AVAudioEngineConfigurationChange) { player, _ in
            // The output changed (say, to Bluetooth), which stops the engine.
            if player.isPlaying, !player.noise.isRunning { player.restart() }
        }
    }

    private func observe(
        _ name: Notification.Name,
        _ action: @escaping @MainActor (Player, [AnyHashable: Any]) -> Void
    ) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self, info)
            }
        }
    }

    private func handleInterruption(_ info: [AnyHashable: Any]) {
        guard let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            guard isPlaying || isWaiting else { return }
            halt()
            resumeAfterInterruption = true
            isWaiting = true
            phrase = "Paused. Carries on after the call or alarm."
        case .ended:
            let raw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: raw)
            guard resumeAfterInterruption else { return }
            resumeAfterInterruption = false
            isWaiting = false
            if options.contains(.shouldResume) {
                phrase = LaunchPhrases.random()
                restart()
            } else {
                phrase = Self.ready
            }
        @unknown default:
            break
        }
    }

    // MARK: - Lock screen

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        handle(center.playCommand) { $0.play() }
        handle(center.pauseCommand) { $0.stop() }
        handle(center.stopCommand) { $0.stop() }
        handle(center.togglePlayPauseCommand) { $0.toggle() }
    }

    private func handle(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
        command.addTarget { [weak self] _ in
            // The system calls these on the main thread.
            MainActor.assumeIsolated { () -> MPRemoteCommandHandlerStatus in
                guard let self else { return .commandFailed }
                action(self)
                return self.errorMessage == nil ? .success : .commandFailed
            }
        }
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: "Brown Noise",
            MPMediaItemPropertyArtist: "Brown Town",
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let image = UIImage(named: "Artwork") {
            info[MPMediaItemPropertyArtwork] = makeArtwork(image)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

/// Outside the class because the system asks for the image on a background thread.
private func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
}
