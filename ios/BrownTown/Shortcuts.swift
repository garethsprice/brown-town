import AppIntents

struct PlayNoiseIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Brown Noise"
    static let description: IntentDescription? = IntentDescription("Plays brown noise until you stop it.")

    @MainActor
    func perform() async throws -> some IntentResult {
        Player.shared.play()
        if let message = Player.shared.errorMessage { throw NoiseError(message: message) }
        return .result()
    }
}

struct StopNoiseIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Stop Brown Noise"
    static let description: IntentDescription? = IntentDescription("Stops the brown noise.")

    @MainActor
    func perform() async throws -> some IntentResult {
        Player.shared.stop()
        return .result()
    }
}

private struct NoiseError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

/// Siri phrases. Apple requires the app's name in each one.
struct BrownTownShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayNoiseIntent(),
            phrases: [
                "Take me to \(.applicationName)",
                "Play \(.applicationName)",
                "Start \(.applicationName)",
            ],
            shortTitle: "Play",
            systemImageName: "moon.zzz.fill"
        )
        AppShortcut(
            intent: StopNoiseIntent(),
            phrases: [
                "Stop \(.applicationName)",
                "Leave \(.applicationName)",
            ],
            shortTitle: "Stop",
            systemImageName: "stop.fill"
        )
    }
}
