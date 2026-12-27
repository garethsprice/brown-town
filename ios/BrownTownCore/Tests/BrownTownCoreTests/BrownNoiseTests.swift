import XCTest
@testable import BrownTownCore

final class BrownNoiseTests: XCTestCase {
    private let sampleRate = 48_000.0

    private func samples(tone: Float, seconds: Double, seed: UInt64 = 42) -> [Float] {
        var noise = BrownNoiseGenerator(sampleRate: sampleRate, seed: seed, tone: tone)
        for _ in 0..<48_000 { _ = noise.next() } // Let the filter settle.
        return (0..<Int(sampleRate * seconds)).map { _ in noise.next() }
    }

    private func rms(_ x: [Float]) -> Double {
        (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(x.count)).squareRoot()
    }

    /// Average power at one frequency (Goertzel over many short blocks).
    private func power(_ x: [Float], at frequency: Double) -> Double {
        let size = 4_800
        let k = 2 * cos(2 * Double.pi * frequency / sampleRate)
        var total = 0.0
        for start in stride(from: 0, to: x.count - size, by: size) {
            var s1 = 0.0, s2 = 0.0
            for i in 0..<size {
                let window = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(size))
                let s0 = Double(x[start + i]) * window + k * s1 - s2
                s2 = s1
                s1 = s0
            }
            total += s1 * s1 + s2 * s2 - k * s1 * s2
        }
        return total
    }

    func testLoudnessStaysTheSameAcrossTones() {
        for tone in [Float(0), 0.25, 0.5, 1] {
            XCTAssertEqual(rms(samples(tone: tone, seconds: 60)), 0.2, accuracy: 0.02, "tone \(tone)")
        }
    }

    func testFallsSixDecibelsPerOctave() {
        let x = samples(tone: Tone.standard, seconds: 60)
        let octaves = 3.0 // 500 Hz to 4 kHz
        let drop = 10 * log10(power(x, at: 500) / power(x, at: 4_000)) / octaves
        XCTAssertEqual(drop, 6, accuracy: 0.5)
    }

    func testBrighterToneHasMoreMidrange() {
        let deep = power(samples(tone: 0, seconds: 20), at: 500)
        let bright = power(samples(tone: 1, seconds: 20), at: 500)
        XCTAssertGreaterThan(bright, deep * 10)
    }

    func testNeverClips() {
        XCTAssertLessThanOrEqual(samples(tone: 0, seconds: 60).map(abs).max()!, 1)
        XCTAssertLessThanOrEqual(BrownNoiseGenerator.softLimit(100), 1)
        XCTAssertGreaterThanOrEqual(BrownNoiseGenerator.softLimit(-100), -1)
        XCTAssertEqual(BrownNoiseGenerator.softLimit(0.5), 0.5)
    }

    func testChangingToneDoesNotClick() {
        var noise = BrownNoiseGenerator(sampleRate: sampleRate, seed: 7, tone: 0)
        var last: Float = 0
        // The biggest step steady noise can make at the brightest tone:
        // input gain (0.109) + leak (0.051) x a full-scale sample.
        let largestNormalStep: Float = 0.165
        for i in 0..<480_000 {
            if i % 512 == 0 { noise.setTone(Float(i / 512 % 2)) }
            let sample = noise.next()
            XCTAssertLessThan(abs(sample - last), largestNormalStep)
            last = sample
        }
    }

    func testSeedsGiveDifferentChannels() {
        let left = samples(tone: 0.25, seconds: 60, seed: 1_234_567)
        let right = samples(tone: 0.25, seconds: 60, seed: 7_654_321)
        let cross = zip(left, right).reduce(0.0) { $0 + Double($1.0) * Double($1.1) } / Double(left.count)
        XCTAssertLessThan(abs(cross) / (0.2 * 0.2), 0.15)
    }

    func testFadeReachesBothEnds() {
        var fade = Fade(sampleRate: 1_000, seconds: 1)
        XCTAssertLessThan(fade.next(on: true), 0.01)
        for _ in 0..<1_100 { _ = fade.next(on: true) }
        XCTAssertEqual(fade.gain, 1)
        for _ in 0..<1_100 { _ = fade.next(on: false) }
        XCTAssertEqual(fade.gain, 0)
    }

    func testPhrases() {
        XCTAssertEqual(LaunchPhrases.all.count, 19)
        XCTAssertTrue(LaunchPhrases.all.contains(LaunchPhrases.random()))
    }
}
