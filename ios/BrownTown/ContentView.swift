import BrownTownCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var player: Player
    @StateObject private var light = RoomLight()
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlOn
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 1
    @State private var scene = TownScene()
    @State private var isAsleep = false
    @State private var touches = 0
    /// The title goes quiet as the windows go dark, and then the launch line has had its moment.
    @State private var isQuiet = false
    @State private var isPhraseDone = false
    @State private var wakes = 0
    @State private var isHinting = false
    @State private var controlsTop = ControlsTop()

    /// With no touch for this long while playing, the screen dims itself.
    private static let sleepyAfter = 15.0

    private var isActive: Bool { player.isPlaying || player.isWaiting }

    /// The colours to settle on. The scene eases to the same ones.
    private var palette: Palette {
        .of(tone: Double(player.tone), night: isActive ? 1 : 0, dusk: light.isDark ? 1 : 0)
    }

    var body: some View {
        GeometryReader { proxy in
            let frame = Frame(size: proxy.size, insets: proxy.safeAreaInsets, textSize: textSize)
            ZStack(alignment: .topLeading) {
                // Without an order, views on their way out can drop behind the picture.
                picture(frame).zIndex(0)
                // Faded things are removed, so assistive apps can't find what nobody can see.
                // If a call or a fault stops the noise, say so even on a sleeping screen.
                if !isAsleep || player.isWaiting {
                    words(frame)
                        .opacity(isAsleep ? 0.6 : veil)
                        .transition(.opacity)
                        .zIndex(1)
                }
                playButton(frame).zIndex(2)
                if !isAsleep {
                    controls(frame)
                        .opacity(veil)
                        .transition(.opacity)
                        .zIndex(3)
                }
                if isAsleep {
                    // The first touch only wakes the screen.
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onEnded { _ in
                            touches += 1
                            wakes += 1
                        })
                        .accessibilityHidden(true)
                        .zIndex(4)
                }
            }
            .frame(width: frame.full.width, height: frame.full.height, alignment: .topLeading)
            .coordinateSpace(.named("screen"))
            .offset(x: -proxy.safeAreaInsets.leading, y: -proxy.safeAreaInsets.top)
        }
        .background(palette.sky[0].color.ignoresSafeArea())
        .animation(isStill ? nil : .easeOut(duration: 2), value: isActive)
        .animation(isStill ? nil : .easeOut(duration: 2), value: light.isDark)
        .animation(isStill ? nil : .easeOut(duration: 2), value: isAsleep)
        .animation(isStill ? nil : .easeOut(duration: 2), value: player.isWaiting)
        .preferredColorScheme(isActive || light.isDark ? .dark : .light)
        .persistentSystemOverlays(isAsleep ? .hidden : .automatic)
        .statusBarHidden(isAsleep)
        .task(id: player.isPlaying) {
            withAnimation(isStill ? nil : .easeOut(duration: 2)) {
                isQuiet = false
                isPhraseDone = false
            }
            guard player.isPlaying else { return }
            // In step with the windows, which take about 12 seconds.
            try? await Task.sleep(for: .seconds(2))
            if Task.isCancelled { return }
            withAnimation(isStill ? nil : .linear(duration: 10)) { isQuiet = true }
            try? await Task.sleep(for: .seconds(10))
            if Task.isCancelled { return }
            withAnimation(isStill ? nil : .easeOut(duration: 1)) { isPhraseDone = true }
        }
        .task(id: Return(wakes: wakes, isOpen: scenePhase == .active)) {
            // How to stop is worth saying after a wake-up, and only then.
            guard scenePhase == .active else { return }
            isHinting = true
            try? await Task.sleep(for: .seconds(6))
            if Task.isCancelled { return }
            withAnimation(isStill ? nil : .easeOut(duration: 1)) { isHinting = false }
        }
        .task(id: Wakefulness(
            isActive: isActive, isOpen: scenePhase == .active, tone: player.tone,
            matchesRoom: player.matchesRoom, touches: touches, hasAssistant: isVoiceOverOn || isSwitchControlOn
        )) {
            isAsleep = false
            // VoiceOver and Switch Control don't send touches, so they couldn't wake it.
            guard isActive, scenePhase == .active, !isVoiceOverOn, !isSwitchControlOn else { return }
            try? await Task.sleep(for: .seconds(Self.sleepyAfter))
            if !Task.isCancelled { isAsleep = true }
        }
    }

    /// Any change here counts as a sign of life.
    private struct Wakefulness: Equatable {
        var isActive, isOpen: Bool
        var tone: Float
        var matchesRoom: Bool
        var touches: Int
        var hasAssistant: Bool
    }

    private struct Return: Equatable {
        var wakes: Int
        var isOpen: Bool
    }

    private var veil: Double { light.isDark ? 0.9 : 1 }

    private func picture(_ frame: Frame) -> some View {
        let input = TownScene.Input(
            isNight: isActive, isPlaying: player.isPlaying, isAsleep: isAsleep, isRoomDark: light.isDark,
            tone: Double(player.tone), loudness: player.swell, isStill: isStill
        )
        var layout = frame.layout
        // Nothing measures the controls while they're gone, so the screen may have turned since.
        if controlsTop.screen == frame.full { layout.controlsTop = controlsTop.y / frame.unit }
        // Thirty frames a second is plenty for something this slow, and saves battery.
        // Fewer once nobody is looking, since that lasts all night.
        let interval = isStill ? 0.25 : isAsleep ? 1.0 / 20 : 1.0 / 30
        return TimelineView(.animation(minimumInterval: interval, paused: scenePhase == .background)) { timeline in
            Canvas { [scene, player] context, _ in
                scene.step(to: timeline.date, input, sound: player.sound)
                scene.draw(context, unit: frame.unit, layout: layout)
            }
        }
        .accessibilityHidden(true)
    }

    private func words(_ frame: Frame) -> some View {
        let lines = frame.isWide ? ["Brown Town"] : ["Brown", "Town"]
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(lines.indices, id: \.self) { i in
                    Text(lines[i])
                        .font(.custom("Shrikhand-Regular", fixedSize: frame.title))
                        .kerning(-0.018 * frame.title)
                        .fixedSize()
                        // Placed by its baseline, which is 1.026 below the top of the font's box.
                        .offset(y: frame.baseline(i) - 1.026 * frame.title)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Brown Town")
            .accessibilityAddTraits(.isHeader)
            .foregroundStyle((isQuiet ? palette.quietInk : palette.ink).color)

            let isPhraseShown = !player.isPlaying || !isPhraseDone || isVoiceOverOn
            if isPhraseShown {
                line(player.errorMessage ?? player.phrase, frame)
                    .accessibilityIdentifier("phrase")
                    .transition(.opacity)
            } else if isHinting {
                line("Tap the moon to stop.", frame)
                    .accessibilityIdentifier("hint")
                    .transition(.opacity)
            }
        }
        .foregroundStyle(palette.ink.color)
        .padding(.leading, frame.left)
    }

    private func line(_ text: String, _ frame: Frame) -> some View {
        Text(text)
            .font(.custom("Jost-Regular", fixedSize: frame.phrase))
            .lineSpacing(-1)
            .frame(width: frame.u(frame.isWide ? 480 : 334), alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.identity)
            .offset(y: frame.phraseTop)
    }

    private func playButton(_ frame: Frame) -> some View {
        let size = frame.u(2 * TownScene.moonRadius + 20)
        return Button { player.toggle() } label: {
            Color.clear.contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: size, height: size)
        .contentShape(.hoverEffect, Circle())
        .accessibilityLabel(isActive ? "Stop brown noise" : "Play brown noise")
        .accessibilityIdentifier("playButton")
        .offset(x: frame.u(frame.layout.moon.x) - size / 2, y: frame.u(frame.layout.moon.y) - size / 2)
    }

    private func controls(_ frame: Frame) -> some View {
        let arrangement = frame.isWide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: frame.u(48)))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: frame.u(6)))
        return arrangement {
            ToneSlider(tone: $player.tone, frame: frame, accent: palette.accent.color)
                .frame(maxWidth: .infinity)
            RoomSwitch(player: player, frame: frame, knob: palette.hills[3].color)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Palette.cream.color)
        .onGeometryChange(for: ControlsTop.self) { [screen = frame.full] proxy in
            ControlsTop(y: proxy.frame(in: .named("screen")).minY, screen: screen)
        } action: { controlsTop = $0 }
        .padding(.leading, frame.left)
        .padding(.trailing, frame.right)
        .padding(.bottom, frame.bottom)
        .frame(width: frame.full.width, height: frame.full.height, alignment: .bottom)
    }
}

/// Where the controls start, and the size of the screen it was measured on.
private struct ControlsTop: Equatable {
    var y = CGFloat.infinity
    var screen = CGSize.zero
}

/// Sizes in the scene's own units, so the type and the picture always fit each other.
private struct Frame {
    let full: CGSize
    let isWide: Bool
    let unit: CGFloat
    let left, right, bottom: CGFloat
    /// The phone's text size, up to what fits.
    let textSize: CGFloat
    let layout: TownScene.Layout
    /// The phrase has the moon below it, so it can't grow as much as the controls.
    let phrase, phraseTop: CGFloat
    private let titleTop: CGFloat

    init(size: CGSize, insets: EdgeInsets, textSize: CGFloat) {
        full = CGSize(
            width: size.width + insets.leading + insets.trailing,
            height: size.height + insets.top + insets.bottom
        )
        isWide = full.width > full.height
        unit = max(0.1, isWide ? min(full.height / 440, full.width / 760) : min(full.width / 390, full.height / 760))
        left = max(insets.leading + 8 * unit, 28 * unit)
        right = max(insets.trailing + 8 * unit, 28 * unit)
        bottom = max(insets.bottom, 8) + (isWide ? 2 : 14) * unit
        self.textSize = min(max(textSize, 0.85), 2)
        titleTop = max(insets.top / unit + 26, isWide ? 56 : 90)

        let units = CGSize(width: full.width / unit, height: full.height / unit)
        phrase = 20 * max(unit, 0.85) * min(self.textSize, 1.1)
        let titleBottom = titleTop + (isWide ? 68 * 0.669 : 84 * (0.669 + 0.88))
        phraseTop = (titleBottom + 18) * unit
        // Leaves room for three lines above the moon. On a short phone it sits lower, by the hills.
        let phraseBottom = (phraseTop + 3.2 * 1.3 * phrase) / unit
        layout = TownScene.Layout(
            size: units,
            text: CGRect(x: 0, y: titleTop - 16, width: isWide ? 560 : 350, height: isWide ? 120 : phraseBottom - titleTop + 16),
            moon: isWide
                ? CGPoint(x: units.width - right / unit - 122, y: units.height * 0.3)
                : CGPoint(x: units.width - 100, y: max(units.height * 0.436, phraseBottom + 4 + TownScene.moonRadius)),
            controlsTop: .infinity
        )
    }

    func u(_ units: CGFloat) -> CGFloat { units * unit }

    /// Small windows shrink the picture, but not the words past reading.
    var textUnit: CGFloat { max(unit, 0.85) }

    var title: CGFloat { u(isWide ? 68 : 84) }

    func baseline(_ line: Int) -> CGFloat {
        u(titleTop) + title * (0.669 + 0.88 * CGFloat(line)) // The capitals are 0.669 tall.
    }

    func font(_ units: CGFloat, medium: Bool = false) -> Font {
        .custom(medium ? "Jost-Medium" : "Jost-Regular", fixedSize: units * textUnit * textSize)
    }
}

private struct ToneSlider: View {
    @Binding var tone: Float
    let frame: Frame
    let accent: Color

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let thumb = frame.u(26)
                let travel = max(1, proxy.size.width - thumb)
                ZStack(alignment: .leading) {
                    Rectangle().frame(height: frame.u(2))
                    Circle()
                        .fill(accent)
                        .frame(width: thumb, height: thumb)
                        .offset(x: travel * CGFloat(tone))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    tone = Float(min(max((drag.location.x - thumb / 2) / travel, 0), 1))
                })
            }
            .frame(height: max(frame.u(44), 44))
            .accessibilityRepresentation {
                Slider(value: $tone, in: 0 ... 1) { Text("Tone, from deeper to brighter") }
                    .accessibilityValue("\(Int(tone * 100)) percent bright")
                    .accessibilityIdentifier("toneSlider")
            }
            HStack {
                Text("Deeper")
                Spacer()
                Text("Brighter")
            }
            .font(frame.font(18))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityHidden(true)
        }
    }
}

private struct RoomSwitch: View {
    @ObservedObject var player: Player
    let frame: Frame
    let knob: Color

    var body: some View {
        let isOn = Binding(get: { player.matchesRoom }, set: { player.setMatchesRoom($0) })
        VStack(alignment: .leading, spacing: 0) {
            Button { isOn.wrappedValue.toggle() } label: {
                HStack {
                    Text("Match the room")
                    Spacer()
                    DrawnSwitch(isOn: player.matchesRoom, knob: knob, unit: frame.unit)
                }
                .font(frame.font(18, medium: true))
                .frame(minHeight: max(frame.u(40), 44))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityRepresentation {
                Toggle("Match the room", isOn: isOn)
                    .accessibilityHint(player.roomStatus.isEmpty ? Player.roomExplained : "")
                    .accessibilityIdentifier("roomToggle")
            }
            // Keeps its line when empty, so nothing jumps when the words change.
            Text(player.roomStatus)
                .font(frame.font(15))
                .opacity(0.85)
                .contentTransition(.identity)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: (player.knowsRoom ? 22 : 44) * frame.textUnit * min(frame.textSize, 1.35), alignment: .topLeading)
                .accessibilityIdentifier("roomStatus")
        }
    }
}

/// Matches the slider: a cream line and a round thumb.
private struct DrawnSwitch: View {
    let isOn: Bool
    let knob: Color
    let unit: CGFloat
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(Palette.cream.color).opacity(isOn ? 1 : 0)
            Capsule().strokeBorder(Palette.cream.color, lineWidth: 2 * unit)
            Circle()
                .fill(isOn ? knob : Palette.cream.color)
                .frame(width: 16 * unit, height: 16 * unit)
                .padding(.horizontal, 5 * unit)
        }
        .frame(width: 46 * unit, height: 26 * unit)
        .animation(isStill ? nil : .easeOut(duration: 0.22), value: isOn)
    }
}

#Preview {
    ContentView()
        .environmentObject(Player.shared)
}
