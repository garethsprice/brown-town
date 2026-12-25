import XCTest
@testable import BrownTownCore

final class RoomFollowingTests: XCTestCase {
    private let rate = 48_000.0
    private let block = 4_800 // 0.1 s, like the microphone delivers

    /// Plays the noise into a made-up room and feeds the microphone back in.
    /// `echo` is how loudly the microphone hears us; `room` is the room's RMS.
    private func simulate(
        seconds: Double, echo: Float, tone: Float = Tone.standard,
        volumeUp: (at: Double, by: Float)? = nil, room: (Double) -> Float
    ) -> [Float] {
        var echo = echo
        var noise = BrownNoiseGenerator(sampleRate: rate, seed: 11, tone: tone)
        var outside = BrownNoiseGenerator(sampleRate: rate, seed: 99, tone: 1)
        var gaps = GapFilter(sampleRate: rate)
        var meter = RoomMeter(sampleRate: rate)
        var follower = RoomFollower()
        var curve = GentleCurve(level: RoomFollower.startLevel)
        var target = RoomFollower.startLevel
        var mic = [Float](repeating: 0, count: block)
        var levels: [Float] = []
        for step in 0..<Int(seconds * 10) {
            if let volumeUp, step == Int(volumeUp.at * 10) {
                echo *= linearGain(decibels: volumeUp.by)
                follower.relearn()
            }
            let level = curve.advance(towards: target, seconds: 0.1)
            levels.append(level)
            let gain = linearGain(decibels: level)
            let outsideGain = room(Double(step) / 10) / BrownNoiseGenerator.targetRMS
            for i in 0..<block {
                mic[i] = gaps.process(noise.next()) * gain * echo + outside.next() * outsideGain
            }
            let heard = mic.withUnsafeBufferPointer { meter.process($0) }
            target = follower.update(room: heard, seconds: 0.1)
        }
        return levels
    }

    func testMicrophoneBarelyHearsOurOwnNoise() {
        for tone in [Float(0), 0.25, 1] {
            var noise = BrownNoiseGenerator(sampleRate: rate, seed: 5, tone: tone)
            var gaps = GapFilter(sampleRate: rate)
            var with = RoomMeter(sampleRate: rate), without = RoomMeter(sampleRate: rate)
            var a = [Float](), b = [Float]()
            for _ in 0..<480_000 { let x = noise.next(); a.append(x); b.append(gaps.process(x)) }
            let plain = a.withUnsafeBufferPointer { without.process($0) }
            let cut = b.withUnsafeBufferPointer { with.process($0) }
            print("GAP DEPTH", tone, zip(plain, cut).map { $0 - $1 })
            for (p, c) in zip(plain, cut) { XCTAssertGreaterThan(p - c, 22) }
        }
    }

    func testSteadyRoomLeavesVolumeAlone() {
        let levels = simulate(seconds: 60, echo: 0.1) { _ in 0.003 }
        print("STEADY", levels.min()!, levels.max()!)
        XCTAssertEqual(levels.max()!, RoomFollower.startLevel, accuracy: 1.5)
        XCTAssertEqual(levels.min()!, RoomFollower.startLevel, accuracy: 1.5)
    }

    func testSuddenNoiseIsCoveredQuicklyThenEasesOff() {
        let levels = simulate(seconds: 110, echo: 0.1) { $0 >= 10 && $0 < 15 ? 0.06 : 0.003 }
        print("SUDDEN", [100, 103, 105, 110, 115, 120, 150, 300, 360, 400, 450, 600, 1000].map { "\($0 / 10)s \(levels[$0])" })
        XCTAssertGreaterThan(levels[115], -5) // Most of the way within 1.5 s
        XCTAssertGreaterThan(levels[300], -5) // Still covering 15 s after it stops
        XCTAssertEqual(levels.last!, RoomFollower.startLevel, accuracy: 1.5)
        for (now, next) in zip(levels, levels.dropFirst()) {
            XCTAssertLessThan(next - now, 2, "rises smoothly")
            XCTAssertLessThan(now - next, 0.1, "falls less than 1 dB a second")
        }
    }

    /// Phone speaker right by the microphone in a silent room: the worst case.
    func testNeverChasesItsOwnSound() {
        for echo in [Float(0.3), 1] {
            let levels = simulate(seconds: 300, echo: echo) { $0 >= 10 && $0 < 13 ? 0.2 : 0.0001 }
            print("ECHO", echo, levels[130], levels.last!)
            XCTAssertGreaterThan(levels[130], -6)
            XCTAssertLessThan(levels.last!, RoomFollower.startLevel + 2)
        }
    }

    func testBumpWhileLearningIsIgnored() {
        let levels = simulate(seconds: 40, echo: 0.1) { $0 >= 2.8 && $0 < 3 ? 0.06 : ($0 > 15 ? 0.06 : 0.003) }
        XCTAssertGreaterThan(levels[180], -5)
    }

    /// Turning the phone up makes our echo louder. That isn't the room.
    func testTurningThePhoneUpIsNotTheRoom() {
        for up in [Float(6), 10, 15] {
            let levels = simulate(seconds: 120, echo: 0.1, volumeUp: (8, up)) { _ in 0.0001 }
            XCTAssertLessThan(levels.max()!, RoomFollower.startLevel + 1.5, "+\(up) dB")
            // While it is still turned up from an earlier noise, too.
            let after = simulate(seconds: 200, echo: 0.1, volumeUp: (20, up)) { $0 >= 10 && $0 < 13 ? 0.2 : 0.0001 }
            XCTAssertEqual(after.last!, RoomFollower.startLevel, accuracy: 2, "+\(up) dB")
        }
    }

    func testStillCoversNoiseAfterTurningThePhoneUp() {
        let levels = simulate(seconds: 40, echo: 0.1, volumeUp: (8, 10)) { $0 >= 20 ? 0.06 : 0.003 }
        XCTAssertGreaterThan(levels[220], -5)
    }

    /// A follower that has learned a quiet room.
    private func settledFollower() -> RoomFollower {
        var follower = RoomFollower()
        for _ in 0..<50 { _ = follower.update(room: [-70, -70, -70], seconds: 0.1) }
        XCTAssertFalse(follower.isLearning)
        return follower
    }

    func testHoldsForTwentySecondsAndNeverPassesFullLevel() {
        var follower = settledFollower()
        XCTAssertEqual(follower.update(room: [-10, -70, -70], seconds: 0.1), 0)
        for _ in 0..<195 { XCTAssertEqual(follower.update(room: [-70, -70, -70], seconds: 0.1), 0) }
        for _ in 0..<10 { _ = follower.update(room: [-70, -70, -70], seconds: 0.1) }
        XCTAssertEqual(follower.update(room: [-70, -70, -70], seconds: 0.1), RoomFollower.startLevel)
    }

    func testMutedMicrophoneIsNotAQuietRoom() {
        var follower = settledFollower()
        let muted = [Float](repeating: RoomMeter.silence, count: 3)
        for _ in 0..<95 { XCTAssertEqual(follower.update(room: muted, seconds: 0.1), RoomFollower.startLevel) }
        XCTAssertFalse(follower.isDeaf)
        for _ in 0..<300 { XCTAssertEqual(follower.update(room: muted, seconds: 0.1), RoomFollower.startLevel) }
        XCTAssertTrue(follower.isDeaf)
        _ = follower.update(room: [-70, -70, -70], seconds: 0.1)
        XCTAssertFalse(follower.isDeaf)
    }

    func testCurveNeverOvershoots() {
        var curve = GentleCurve(level: -12)
        for _ in 0..<5 { _ = curve.advance(towards: 0, seconds: 0.08) }
        let turning = curve.level
        for _ in 0..<2_000 {
            let level = curve.advance(towards: -12, seconds: 0.08)
            XCTAssertLessThanOrEqual(level, turning)
            XCTAssertGreaterThanOrEqual(level, -12.001)
        }
    }
}
