import AVFoundation
import BrownTownCore
import MediaPlayer
import UIKit

/// Plays until told to stop, and keeps the lock screen and Siri in step.
@MainActor
final class Player: ObservableObject {
    static let shared = Player()

    @Published private(set) var isPlaying = false
    @Published private(set) var phrase = "Ready when you are."
    @Published private(set) var errorMessage: String?
    @Published var tone: Float {
        didSet {
            UserDefaults.standard.set(tone, forKey: Self.toneKey)
            noise.setTone(tone)
        }
    }

    private static let toneKey = "tone"
    private let noise = NoiseEngine()
    private var resumeAfterInterruption = false
    private var pendingPause: Task<Void, Never>?

    private init() {
        tone = UserDefaults.standard.object(forKey: Self.toneKey) as? Float ?? Tone.standard
        noise.setTone(tone)
        setUpRemoteCommands()
        observeAudioSession()
    }

    func toggle() {
        isPlaying ? stop() : play()
    }

    func play() {
        guard !isPlaying else { return }
        do {
            try startAudio()
            phrase = LaunchPhrases.random()
        } catch {
            // A failed start is always shown, never a silent "playing" screen.
            errorMessage = "Couldn't start the noise. \(error.localizedDescription)"
        }
        updateNowPlaying()
    }

    func stop() {
        resumeAfterInterruption = false
        errorMessage = nil
        guard isPlaying else { return }
        isPlaying = false
        noise.fadeOut()
        updateNowPlaying()
        pendingPause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(NoiseEngine.fadeSeconds + 0.1))
            guard !Task.isCancelled else { return }
            self?.noise.pause()
        }
    }

    private func startAudio() throws {
        pendingPause?.cancel()
        let session = AVAudioSession.sharedInstance()
        // .playback carries on with the screen locked and the silent switch on.
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        try noise.start()
        isPlaying = true
        errorMessage = nil
    }

    /// Stops at once, with no fade.
    private func halt() {
        pendingPause?.cancel()
        noise.pause()
        isPlaying = false
        updateNowPlaying()
    }

    private func restart() {
        do {
            try startAudio()
        } catch {
            halt()
            errorMessage = "The noise stopped. \(error.localizedDescription)"
        }
        updateNowPlaying()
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
                player.halt()
            }
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { player, _ in
            let wasPlaying = player.isPlaying
            player.noise.rebuild()
            player.isPlaying = false
            if wasPlaying { player.restart() }
        }
        observe(.AVAudioEngineConfigurationChange) { player, _ in
            // The output changed (say, to Bluetooth), which stops the engine.
            if player.isPlaying, !player.noise.graph.isRunning { player.restart() }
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
            guard isPlaying else { return }
            halt()
            resumeAfterInterruption = true
        case .ended:
            let raw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: raw)
            if resumeAfterInterruption, options.contains(.shouldResume) { restart() }
            resumeAfterInterruption = false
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
