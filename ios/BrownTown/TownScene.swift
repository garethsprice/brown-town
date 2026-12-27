import BrownTownCore
import SwiftUI

/// The town. It works in units: a phone is about 390 wide, whatever its size in points.
/// `step` moves time on and `draw` paints the result.
final class TownScene {
    struct Input {
        var isNight: Bool
        var isPlaying: Bool
        var isAsleep: Bool
        var isRoomDark: Bool
        var tone: Double
        /// How far Match the room has turned us up, 0 to 1.
        var loudness: Double
        var isStill: Bool
    }

    /// Where things go, in units.
    struct Layout {
        var size: CGSize
        /// The static is fainter here, to keep the words readable.
        var text: CGRect
        var moon: CGPoint
        /// The nearest hill rises to sit behind the controls, however tall the text makes them.
        var controlsTop: CGFloat
    }

    static let moonRadius: CGFloat = 46

    /// 0 at sunset, 1 at night.
    private var night = 0.0
    private var tone = 0.0
    /// 0 in a light room, 1 in a dark one.
    private var dusk = 1.0
    private var dim = 0.0
    private var loudness = 0.0
    private var isStatic = 0.0
    private var time = 0.0
    private var playedFor = 0.0
    private var last: Date?
    private var sky = StaticSky()

    func step(to now: Date, _ input: Input, sound: SoundWindow) {
        let gap = last.map { now.timeIntervalSince($0) } ?? 0
        // Away for a while: carry on from where we were, but let the lights go out.
        let seconds = min(max(gap, 0), input.isStill ? 1 : 0.1)
        playedFor = input.isNight ? playedFor + max(gap, 0) : 0
        if last == nil {
            // Opened while it was already playing: the town is asleep by now.
            night = input.isNight ? 1 : 0
            isStatic = input.isPlaying ? 1 : 0
            tone = input.tone
            dusk = input.isRoomDark ? 1 : 0
            if input.isPlaying { playedFor = 60 }
        }
        last = now

        func ease(_ value: inout Double, _ target: Double, _ speed: Double) {
            value = input.isStill ? target : value + (target - value) * (1 - exp(-seconds * speed))
        }
        if !input.isStill { time += seconds * (0.35 + 0.65 * night) }
        ease(&night, input.isNight ? 1 : 0, 1.5)
        ease(&dim, input.isAsleep ? 1 : 0, 0.9)
        ease(&tone, input.tone, 6)
        ease(&dusk, input.isRoomDark ? 1 : 0, 1.5)
        ease(&loudness, input.loudness, input.loudness > loudness ? 3 : 0.7)
        ease(&isStatic, input.isPlaying && playedFor > 1.5 ? 1 : 0, 0.7)
        if isStatic > 0.01 {
            // Slower when asleep, so what's left of the sky barely moves.
            sky.step(seconds: seconds * (1 - 0.5 * dim), tone: input.tone, isStill: input.isStill, listen: sound.read)
        }
    }

    func draw(_ context: GraphicsContext, unit: CGFloat, layout: Layout) {
        var context = context
        context.scaleBy(x: unit, y: unit)
        let size = layout.size
        let palette = Palette.of(tone: tone, night: night, dusk: dusk)
        let whole = Path(CGRect(origin: .zero, size: size))

        context.fill(whole, with: .color(palette.sky[0].color))
        // The words sit wholly in the top band.
        let line = max(0.4 * size.height, layout.text.maxY + 8)
        let bands = [(line, 2.0, palette.sky[1].mix(palette.sky[2], 0.5)), (line + 0.085 * size.height, 4, palette.sky[3])]
        for (top, phase, color) in bands {
            let land = land(size) { x in top + sin(x * 0.012 + phase + self.time * 0.12) * 7 }
            context.fill(land, with: .color(color.color))
        }
        drawSky(context, palette, layout)
        drawMoon(context, palette, layout.moon)
        drawTown(context, palette, layout)
        if dim > 0.01 {
            context.fill(whole, with: .color(RGB(integerLiteral: 0x0C0502).color.opacity(0.62 * dim)))
        }
    }

    private func land(_ size: CGSize, line: (Double) -> Double) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: size.height))
            for x in stride(from: 0, through: size.width + 5, by: 5) {
                path.addLine(to: CGPoint(x: x, y: line(x)))
            }
            path.addLine(to: CGPoint(x: size.width + 5, y: size.height))
            path.closeSubpath()
        }
    }

    // MARK: - The sky

    private static let brightnesses = 10
    private static let sizes = 3

    private func drawSky(_ context: GraphicsContext, _ palette: Palette, _ layout: Layout) {
        sky.fit(width: layout.size.width, height: layout.size.height)
        let dark = min(max((night - 0.4) / 0.6, 0), 1)
        guard dark > 0 else { return }
        // Thousands of dots a frame, so draw them in batches of the same brightness and size.
        var batches = [Path](repeating: Path(), count: Self.brightnesses * Self.sizes)
        for grain in sky.grains {
            // The dark side of the moon is solid.
            if hypot(grain.x - layout.moon.x, grain.y - layout.moon.y) < Self.moonRadius + 2 { continue }
            let isOverText = layout.text.contains(CGPoint(x: grain.x, y: grain.y))
            let star = grain.isStar && !isOverText ? 0.55 + 0.3 * sin(time * 0.8 + grain.phase) : 0
            let noise = grain.level * grain.level * 1.7 * (1 + 0.6 * loudness) * (isOverText ? 0.22 : 1)
            let alpha = dark * (1 - 0.45 * dim) * (star * (1 - isStatic) + max(noise, star * 0.8) * isStatic)
            if alpha < 0.03 { continue }
            let brightness = min(Self.brightnesses - 1, Int(alpha * Double(Self.brightnesses)))
            let size = min(Self.sizes - 1, Int((grain.size - 0.6) / 1.3 * Double(Self.sizes)))
            let radius = 0.75 + Double(size) * 0.36
            batches[brightness * Self.sizes + size].addEllipse(
                in: CGRect(x: grain.x - radius, y: grain.y - radius, width: 2 * radius, height: 2 * radius)
            )
        }
        for (i, batch) in batches.enumerated() where !batch.isEmpty {
            let alpha = (Double(i / Self.sizes) + 0.5) / Double(Self.brightnesses)
            context.fill(batch, with: .color(palette.moon.color.opacity(alpha)))
        }
    }

    /// The sun you tap becomes the moon.
    private func drawMoon(_ context: GraphicsContext, _ palette: Palette, _ at: CGPoint) {
        var moon = circle(at, Self.moonRadius)
        if night > 0.01 {
            // A bite slides in from the left, and the sky shows through it.
            let shadow = CGPoint(x: at.x - 20 - (1 - night) * 80, y: at.y - 10)
            moon = moon.subtracting(circle(shadow, Self.moonRadius - 3))
        }
        context.fill(moon, with: .color(palette.moon.color))
        let fade = 1 - night * 2
        guard fade > 0 else { return }
        let triangle = polygon([(-8, -13), (14, 0), (-8, 13)]).offsetBy(dx: at.x, dy: at.y)
        let color = palette.hills[0].mix(palette.roof, dusk).color
        var icon = context
        icon.opacity = fade
        icon.drawLayer { layer in
            layer.fill(triangle, with: .color(color))
            layer.stroke(triangle, with: .color(color), style: StrokeStyle(lineWidth: 5, lineJoin: .round))
        }
    }

    // MARK: - The town

    // One entry for each hill, far to near.
    private static let hills = [0.535, 0.60, 0.668, 0.735]
    private static let swell = [26.0, 22, 16, 12]
    private static let wave = [0.011, 0.013, 0.012, 0.012]
    private static let phase = [0.4, 2.6, 4.6, 1.2]
    private static let distance = [465.0, 415, 510, 390]

    private func hill(_ i: Int, _ x: Double, _ layout: Layout) -> Double {
        var top = Self.hills[i] * layout.size.height
        if i == 3 { top = min(top, layout.controlsTop) }
        let ripple = sin(x * (0.011 + tone * 0.016) + Self.phase[i] * 2 - time * (0.5 + 0.12 * Double(i)))
        return top - sin(x * Self.wave[i] + Self.phase[i]) * Self.swell[i]
            - ripple * (3 + night * 7 + loudness * 5)
    }

    private func drawTown(_ context: GraphicsContext, _ palette: Palette, _ layout: Layout) {
        var windows = 0
        for i in 0 ... 3 {
            context.fill(land(layout.size) { self.hill(i, $0, layout) }, with: .color(palette.hills[i].color))
            // Wide screens get more town, not a stretched one. Each hill repeats at its own
            // distance, and every other time in mirror image, so it never looks copied.
            for (n, left) in stride(from: 0, to: layout.size.width, by: Self.distance[i]).enumerated() {
                for home in Self.town where home.hill == i {
                    let x = left + (n % 2 == 0 ? home.x : 390 - home.x)
                    if hidesMoon(home, x, layout) { continue }
                    var place = context
                    place.translateBy(x: x, y: hill(i, x, layout) + 5)
                    place.scaleBy(x: home.size, y: home.size)
                    drawHome(place, home, palette, windows: &windows)
                }
            }
        }
    }

    /// Ignores the ripple, so a home never comes and goes.
    private func hidesMoon(_ home: Home, _ x: Double, _ layout: Layout) -> Bool {
        let i = home.hill
        let hill = Self.hills[i] * layout.size.height - sin(x * Self.wave[i] + Self.phase[i]) * Self.swell[i]
        let roof = hill - 10 - 50 * home.size
        return abs(x - layout.moon.x) < Self.moonRadius + 34 * home.size && roof < layout.moon.y + Self.moonRadius + 6
    }

    private func drawHome(_ context: GraphicsContext, _ home: Home, _ palette: Palette, windows: inout Int) {
        let wall = GraphicsContext.Shading.color(palette.wall.mix(palette.hills[home.hill], 0.12 + 0.4 * night).color)
        let roof = GraphicsContext.Shading.color(palette.roof.color)
        func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Path {
            Path(CGRect(x: x, y: y, width: width, height: height))
        }
        func window(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
            // Lights go out one by one over about 12 seconds.
            let bedtime = 1.5 + Double(windows * 7 % 17) * 0.62
            windows += 1
            let lit = max(1 - night, min(max((bedtime - playedFor) * 1.5, 0), 1))
            context.fill(box(x, y, width, height), with: .color(palette.roof.mix(palette.window, lit).color))
        }
        switch home.kind {
        case .cabin:
            context.fill(polygon([(-25, 0), (0, -50), (25, 0)]), with: roof)
            context.fill(polygon([(-17, 0), (0, -36), (17, 0)]), with: wall)
            window(-7, -15, 6, 9)
            window(1, -15, 6, 9)
        case .ranch:
            context.fill(box(17, -46, 7, 20), with: roof)
            context.fill(box(-28, -26, 56, 30), with: wall)
            context.fill(polygon([(-34, -24), (34, -37), (34, -30), (-34, -17)]), with: roof)
            window(-20, -12, 11, 9)
            window(-4, -13, 11, 9)
            window(12, -15, 9, 9)
        case .tree:
            context.fill(box(-1.5, -10, 3, 14), with: .color(palette.tree.color))
            let leaves = Path(ellipseIn: CGRect(x: -10, y: -46, width: 20, height: 40))
            context.fill(leaves, with: .color(palette.tree.color))
        }
    }

    private func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
    }

    private func polygon(_ points: [(Double, Double)]) -> Path {
        Path { path in
            path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
            path.closeSubpath()
        }
    }

    private enum Kind { case cabin, ranch, tree }

    private struct Home {
        let hill: Int
        let x: Double
        let kind: Kind
        let size: Double

        init(_ hill: Int, _ x: Double, _ kind: Kind, _ size: Double) {
            self.hill = hill
            self.x = x
            self.kind = kind
            self.size = size
        }
    }

    private static let town = [
        Home(0, 72, .ranch, 0.6), Home(0, 200, .cabin, 0.62), Home(0, 352, .tree, 0.7),
        Home(1, 34, .tree, 0.95), Home(1, 176, .cabin, 0.9),
        Home(1, 252, .ranch, 0.9), Home(1, 299, .tree, 0.9),
        Home(2, 74, .ranch, 1.25), Home(2, 128, .tree, 1.2),
        Home(2, 312, .cabin, 1.25), Home(2, 358, .tree, 1.25),
    ]
}

extension RGB {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}
