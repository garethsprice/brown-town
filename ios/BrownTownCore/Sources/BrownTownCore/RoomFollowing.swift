import Foundation

// "Match the room": the noise gets louder when the room does.
//
// The microphone hears our own noise too, and reacting to that would turn it up
// for ever. So we cut narrow gaps in the noise (GapFilter) and listen only inside
// those gaps (RoomMeter). What the microphone hears there is the room.

/// The bands we keep out of the noise and listen in instead.
public enum ListeningBands {
    /// Rumble and bass through a wall, voices, and sharper sounds.
    static let centers: [Double] = [170, 640, 2_300]
}

/// A second-order filter. Double precision keeps the low bands accurate.
struct Biquad {
    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var z1 = 0.0, z2 = 0.0

    static func bandPass(center: Double, q: Double, sampleRate: Double) -> Biquad {
        make(center, q, sampleRate) { alpha, _ in (alpha, 0, -alpha) }
    }

    static func notch(center: Double, q: Double, sampleRate: Double) -> Biquad {
        make(center, q, sampleRate) { _, cosine in (1, -2 * cosine, 1) }
    }

    private static func make(
        _ center: Double, _ q: Double, _ sampleRate: Double,
        _ numerator: (Double, Double) -> (Double, Double, Double)
    ) -> Biquad {
        let w = 2 * Double.pi * center / sampleRate
        let alpha = sin(w) / (2 * q)
        let a0 = 1 + alpha
        let b = numerator(alpha, cos(w))
        var filter = Biquad()
        (filter.b0, filter.b1, filter.b2) = (b.0 / a0, b.1 / a0, b.2 / a0)
        filter.a1 = -2 * cos(w) / a0
        filter.a2 = (1 - alpha) / a0
        return filter
    }

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// Cuts the listening bands out of one channel of noise. Safe on the audio thread.
public struct GapFilter {
    // Fixed fields, not an array, so the audio thread never touches the heap.
    private var a, b, c, d, e, f: Biquad

    public init(sampleRate: Double) {
        // Two notches side by side make a gap with a flat bottom.
        func notch(_ band: Int, _ offset: Double) -> Biquad {
            .notch(center: ListeningBands.centers[band] * offset, q: 2, sampleRate: sampleRate)
        }
        a = notch(0, 0.97); b = notch(0, 1.03)
        c = notch(1, 0.97); d = notch(1, 1.03)
        e = notch(2, 0.97); f = notch(2, 1.03)
    }

    public mutating func process(_ x: Float) -> Float {
        var y = Double(x)
        y = a.process(y); y = b.process(y); y = c.process(y)
        y = d.process(y); y = e.process(y); y = f.process(y)
        return Float(y)
    }
}

/// Measures how loud the room is in each listening band, in decibels.
public struct RoomMeter {
    public static let silence: Float = -120

    private struct Band {
        var first, second: Biquad
        var power = 0.0
        let smoothing: Double
    }

    private var bands: [Band]

    public init(sampleRate: Double) {
        bands = ListeningBands.centers.map { center in
            // Low bands are narrower, so they need longer for a steady reading.
            let seconds = center < 300 ? 0.6 : 0.25
            return Band(
                first: .bandPass(center: center, q: 9, sampleRate: sampleRate),
                second: .bandPass(center: center, q: 9, sampleRate: sampleRate),
                smoothing: 1 - exp(-1 / (sampleRate * seconds))
            )
        }
    }

    public mutating func process(_ samples: UnsafeBufferPointer<Float>) -> [Float] {
        // Exact zeros come from a muted microphone, never from a real room.
        guard samples.contains(where: { $0 != 0 }) else {
            return bands.map { _ in Self.silence }
        }
        for i in bands.indices {
            var band = bands[i]
            for sample in samples {
                let y = band.second.process(band.first.process(Double(sample)))
                band.power += band.smoothing * (y * y - band.power)
            }
            bands[i] = band
        }
        return bands.map { max(Self.silence, Float(10 * log10($0.power + 1e-12))) }
    }
}

/// Decides how loud the noise should be, from what the room is doing.
public struct RoomFollower {
    /// Starts well below full level to leave room to rise. It never goes above
    /// full level, so it is never louder than the steady mode at the same volume.
    public static let startLevel: Float = -12
    public static let quietest: Float = -16
    public static let loudest: Float = 0

    static let settleSeconds = 1.5
    static let learnSeconds = 2.0
    /// Remembers the loudest recent moment, so it doesn't pump between snores.
    static let holdSeconds = 20.0
    /// Ignores changes this small (dB).
    static let deadBand: Float = 4
    /// Must stay below 1, so hearing a little of itself can't build up for ever.
    static let slope: Float = 0.75

    /// How long a dead microphone may deliver nothing before we give up on it.
    static let deafSeconds = 10.0

    private var elapsed = 0.0
    private var check = EchoCheck()
    private var settle = Self.settleSeconds
    /// Time left for our own sound to ease down after a relearn.
    private var easing = 0.0
    private var silentFor = 0.0
    private var learned: [[Float]] = []
    private var usual: [Float]?
    private var target = Self.startLevel
    private var recent: [(age: Double, level: Float)] = []

    public init() {}

    public var isLearning: Bool { usual == nil }

    /// The microphone has delivered nothing at all for a while.
    public var isDeaf: Bool { silentFor >= Self.deafSeconds }

    /// Call when our own sound changes: the phone's volume, or the tone. What leaks
    /// back into the gaps changes too, and must not pass for a change in the room.
    public mutating func relearn() {
        // If we had turned up, ease back down first, or we'd learn our own echo.
        if target > Self.startLevel + 1 { easing = Self.holdSeconds }
        settle = max(easing, Self.settleSeconds)
        elapsed = 0
        learned = []
        usual = nil
        recent = []
        check = EchoCheck()
        target = Self.startLevel
    }

    /// Returns the level to move towards, in dB below full level.
    public mutating func update(room: [Float], seconds: Double) -> Float {
        easing = max(0, easing - seconds)
        // Silence means the system has muted the microphone, or it hasn't woken up
        // yet. It isn't a quiet room.
        guard room.contains(where: { $0 > RoomMeter.silence + 1 }) else {
            silentFor += seconds
            if isLearning { (elapsed, learned) = (0, []) }
            return target
        }
        silentFor = 0
        guard let usual else {
            learn(room, seconds)
            return target
        }
        let change = zip(room, usual).map { $0 - $1 }.max() ?? 0
        let beyond = change > 0 ? max(0, change - Self.deadBand) : min(0, change + Self.deadBand)
        let wanted = min(max(Self.startLevel + Self.slope * beyond, Self.quietest), Self.loudest)

        for i in recent.indices { recent[i].age += seconds }
        // Older and quieter readings can never be the maximum again.
        recent.removeAll { $0.age > Self.holdSeconds || $0.level <= wanted }
        recent.append((0, wanted))
        let before = target
        target = recent[0].level
        guard target > Self.startLevel + 1, target <= before + 1 else {
            check = EchoCheck()
            return target
        }
        guard let holdBack = check.update(change: change, seconds: seconds) else {
            relearn()
            return target
        }
        return target - holdBack
    }

    private mutating func learn(_ room: [Float], _ seconds: Double) {
        elapsed += seconds
        guard elapsed > settle else { return }
        learned.append(room)
        guard elapsed >= settle + Self.learnSeconds else { return }
        // A low reading, not the average, so one bump doesn't count as normal.
        usual = room.indices.map { band in
            let sorted = learned.map { $0[band] }.sorted()
            return sorted[sorted.count / 3]
        }
        learned = []
    }
}

/// Finds out whether a lasting "loud room" is really our own echo, which can grow
/// without us knowing: a speaker's own volume knob, or a phone that got moved.
///
/// It dips our level a little. If the room gets quieter by as much, it was us.
/// Televisions and snoring go up and down by themselves, so it only trusts steady
/// readings, and only when three checks in a row agree.
private struct EchoCheck {
    private static let dip = 4.0
    private static let firstAfter = 120.0
    private static let confirmAfter = 60.0
    private static let againAfter = 900.0
    private static let dipSeconds = 35.0
    private static let returnSeconds = 20.0
    private static let listenSeconds = 10.0
    /// Our own echo wobbles by less than this (standard deviation, dB).
    private static let mostSpread = 1.2

    private struct Readings {
        private var sum = 0.0
        private var squares = 0.0
        private var count = 0.0
        var average: Double { sum / max(count, 1) }
        var isSteady: Bool {
            count > 0 && squares / count - average * average < EchoCheck.mostSpread * EchoCheck.mostSpread
        }

        mutating func add(_ x: Double) {
            sum += x
            squares += x * x
            count += 1
        }
    }

    private var due = Self.firstAfter
    private var time = 0.0
    private var agreed = 0
    private var hasDipped = false
    private var before = Readings()
    private var after = Readings()

    init() {}

    /// Returns how many dB to hold back for now, or nil if the noise is our own echo.
    mutating func update(change: Float, seconds: Double) -> Float? {
        time += seconds
        if time < due {
            if time > due - Self.listenSeconds { before.add(Double(change)) }
            // Come back up slowly after a dip, so nobody notices.
            return hasDipped ? Float(max(0, Self.dip * (1 - time / Self.returnSeconds))) : 0
        }
        if time < due + Self.dipSeconds {
            if time > due + Self.dipSeconds - Self.listenSeconds { after.add(Double(change)) }
            return Float(Self.dip)
        }
        let drop = before.average - after.average
        let looksLikeUs = before.isSteady && after.isSteady && drop > Self.dip / 2 && drop < Self.dip * 1.5
        agreed = looksLikeUs ? agreed + 1 : 0
        if agreed == 3 { return nil }
        // Real noise can last for hours, so don't keep dipping through it.
        due = looksLikeUs ? Self.confirmAfter : Self.againAfter
        time = 0
        hasDipped = true
        before = Readings()
        after = Readings()
        return Float(Self.dip)
    }
}

/// Moves the level along a smooth S-curve: about a second up, most of a minute down.
public struct GentleCurve {
    static let riseSeconds = 0.3
    static let fallSeconds = 10.0

    public private(set) var level: Float
    private var speed = 0.0

    public init(level: Float) {
        self.level = level
    }

    /// A critically damped spring, solved exactly, so any step size is stable.
    public mutating func advance(towards target: Float, seconds: Double) -> Float {
        let rising = target > level
        if !rising { speed = min(speed, 0) } // Turning round mustn't overshoot.
        let w = 1 / (rising ? Self.riseSeconds : Self.fallSeconds)
        let distance = Double(level - target)
        let pull = speed + w * distance
        let decay = exp(-w * seconds)
        level = target + Float((distance + pull * seconds) * decay)
        speed = (speed - w * pull * seconds) * decay
        return level
    }
}

public func linearGain(decibels: Float) -> Float {
    pow(10, decibels / 20)
}
