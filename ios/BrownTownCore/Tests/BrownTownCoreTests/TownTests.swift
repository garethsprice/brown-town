import Foundation
import XCTest
@testable import BrownTownCore

final class TownTests: XCTestCase {
    func testRoomDoesNotFlickerAtTheEdge() {
        var room = Darkness()
        XCTAssertTrue(room.isDark, "dark until told otherwise")
        XCTAssertTrue(room.update(brightness: 0.36, hour: 12))
        XCTAssertFalse(room.update(brightness: 0.6, hour: 12))
        XCTAssertFalse(room.update(brightness: 0.36, hour: 12))
        XCTAssertTrue(room.update(brightness: 0.2, hour: 12))
        XCTAssertTrue(room.update(brightness: 0.36, hour: 12))
    }

    func testLateAtNightIsAlwaysDark() {
        var room = Darkness()
        XCTAssertFalse(room.update(brightness: 1, hour: 20))
        XCTAssertTrue(room.update(brightness: 1, hour: 21))
        XCTAssertTrue(room.update(brightness: 1, hour: 5))
        XCTAssertFalse(room.update(brightness: 1, hour: 6))
    }

    /// WCAG AA for normal text, in every settled state of the screen.
    func testTextIsReadableAtEveryTone() {
        for tone in stride(from: 0.0, through: 1, by: 0.05) {
            for (night, dusk) in [(0.0, 0.0), (0, 1), (1, 0), (1, 1)] {
                let p = Palette.of(tone: tone, night: night, dusk: dusk)
                for sky in p.sky.prefix(2) {
                    XCTAssertGreaterThan(contrast(p.ink, sky), 4.5, "sky at tone \(tone), night \(night), dusk \(dusk)")
                }
                XCTAssertGreaterThan(contrast(Palette.cream, p.hills[3]), 4.5, "controls at tone \(tone)")
            }
        }
    }

    func testMoonOutshinesTheQuietTitle() {
        for tone in stride(from: 0.0, through: 1, by: 0.05) {
            let p = Palette.of(tone: tone, night: 1, dusk: 0)
            XCTAssertGreaterThan(contrast(p.quietInk, p.sky[0]), 2, "still readable at tone \(tone)")
            XCTAssertGreaterThan(contrast(p.moon, p.quietInk), 2, "moon at tone \(tone)")
        }
    }

    func testDarkRoomIsMuchDimmer() {
        for tone in [0.0, 0.4, 1] {
            let light = Palette.of(tone: tone, night: 0, dusk: 0)
            let dark = Palette.of(tone: tone, night: 0, dusk: 1)
            XCTAssertLessThan(luminance(dark.sky[0]), luminance(light.sky[0]) / 3)
            XCTAssertLessThan(luminance(dark.moon), luminance(light.moon) / 1.8)
        }
    }

    /// Deep noise should gather in clouds: neighbours alike. Bright noise should be finer.
    func testSkyFollowsTheSound() {
        let deep = roughness(tone: 0)
        let bright = roughness(tone: 1)
        XCTAssertLessThan(deep * 1.5, bright, "deep \(deep), bright \(bright)")
    }

    func testListensAgainWhenItShould() {
        func listens(isStill: Bool, tones: [Double], seconds: Double) -> Int {
            var sky = StaticSky()
            sky.fit(width: 390, height: 844)
            var count = 0
            for tone in tones {
                for _ in 0 ..< Int(seconds * 10) {
                    sky.step(seconds: 0.1, tone: tone, isStill: isStill) { _, _ in count += 1 }
                }
            }
            return count
        }
        XCTAssertEqual(listens(isStill: false, tones: [0.2], seconds: 6), 1)
        XCTAssertEqual(listens(isStill: false, tones: [0.2], seconds: 10), 2, "drifts on to new sound")
        XCTAssertEqual(listens(isStill: true, tones: [0.2], seconds: 30), 1, "nothing jumps with Reduce Motion")
        XCTAssertEqual(listens(isStill: true, tones: [0.2, 0.8], seconds: 2), 2, "follows the slider")
    }

    func testSilenceGivesAFlatSky() {
        var sky = StaticSky()
        sky.fit(width: 390, height: 844)
        sky.step(seconds: 0.1, tone: 0.25, isStill: true) { _, _ in }
        let levels = sky.grains.map(\.level)
        XCTAssertEqual(levels.min()!, levels.max()!, accuracy: 1e-9)
    }

    private func roughness(tone: Double) -> Double {
        var sum = 0.0
        for seed in 1 ... 20 as ClosedRange<UInt64> {
            var l = BrownNoiseGenerator(sampleRate: 48_000, seed: seed, tone: Float(tone))
            var r = BrownNoiseGenerator(sampleRate: 48_000, seed: seed + 100, tone: Float(tone))
            for _ in 0 ..< 48_000 { _ = l.next(); _ = r.next() }
            var sky = StaticSky()
            sky.fit(width: 390, height: 844)
            sky.step(seconds: 0.1, tone: tone, isStill: true) { left, right in
                for i in left.indices { left[i] = l.next(); right[i] = r.next() }
            }
            let levels = sky.grains.map(\.level)
            sum += zip(levels, levels.dropFirst()).map { abs($0 - $1) }.reduce(0, +) / Double(levels.count)
        }
        return sum
    }

    private func luminance(_ c: RGB) -> Double {
        func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
    }

    private func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
