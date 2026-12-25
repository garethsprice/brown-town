import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var player: Player
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // An iPhone on its side is too short to stack everything.
        let layout = verticalSizeClass == .compact
            ? AnyLayout(HStackLayout(spacing: 48))
            : AnyLayout(VStackLayout(spacing: 36))

        layout {
            PlayButton(isPlaying: player.isPlaying || player.isWaiting, action: { player.toggle() })
            VStack(spacing: 24) {
                message
                ToneSlider(tone: $player.tone)
                RoomToggle(player: player)
            }
            .frame(maxWidth: 420)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.night.ignoresSafeArea())
    }

    private var message: some View {
        VStack(spacing: 12) {
            Text("Brown Town")
                .font(.system(.largeTitle, design: .serif, weight: .semibold))
                .foregroundStyle(Color.cream)
                .accessibilityAddTraits(.isHeader)
            Text(player.errorMessage ?? player.phrase)
                .font(.system(.body, design: .serif))
                .foregroundStyle(Color.cream.opacity(0.75))
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .minimumScaleFactor(0.7)
                .frame(minHeight: 72, alignment: .top)
        }
    }
}

private struct PlayButton: View {
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color.night)
                .offset(x: isPlaying ? 0 : 5) // A play triangle looks off-centre otherwise.
                .frame(width: 200, height: 200)
                .background(Circle().fill(isPlaying ? Color.ember.opacity(0.7) : Color.ember))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "Stop brown noise" : "Play brown noise")
        .accessibilityIdentifier("playButton")
    }
}

private struct ToneSlider: View {
    @Binding var tone: Float

    var body: some View {
        VStack(spacing: 6) {
            Slider(value: $tone, in: 0 ... 1) { Text("Tone") }
                .tint(Color.ember)
                .accessibilityValue("\(Int(tone * 100)) percent bright")
            HStack {
                Text("Deeper")
                Spacer()
                Text("Brighter")
            }
            .font(.footnote)
            .foregroundStyle(Color.cream.opacity(0.7))
            .accessibilityHidden(true)
        }
    }
}

private struct RoomToggle: View {
    @ObservedObject var player: Player

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { player.matchesRoom },
                set: { player.setMatchesRoom($0) }
            )) {
                Text("Match the room")
                    .foregroundStyle(Color.cream)
            }
            .tint(Color.ember)
            .accessibilityIdentifier("roomToggle")

            if player.isListening {
                ProgressView(value: player.roomLevel)
                    .tint(Color.ember)
                    .animation(.easeInOut(duration: 1), value: player.roomLevel)
                    .accessibilityHidden(true)
            }
            Text(player.roomStatus)
                .font(.footnote)
                .foregroundStyle(Color.cream.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("roomStatus")
        }
    }
}

private extension Color {
    static let night = Color(red: 0.086, green: 0.055, blue: 0.035)
    static let ember = Color(red: 0.78, green: 0.50, blue: 0.29)
    static let cream = Color(red: 0.95, green: 0.89, blue: 0.80)
}

#Preview {
    ContentView()
        .environmentObject(Player.shared)
        .preferredColorScheme(.dark)
}
