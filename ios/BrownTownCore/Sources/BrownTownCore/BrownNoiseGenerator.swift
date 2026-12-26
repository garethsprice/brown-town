import Foundation

/// Endless brown noise for one channel: white noise through a leaky integrator.
///
/// It never repeats audibly, so there is no loop to hide. Nothing here allocates
/// or locks, so it is safe to call from the audio thread.
public struct BrownNoiseGenerator {
    /// Output level (RMS, full scale = 1). Leaves about 14 dB for peaks.
    public static let targetRMS: Float = 0.2

    private var randomState: UInt64
    private var level: Float = 0
    private var leak: Float = 0
    private var inputGain: Float = 0
    private let sampleRate: Double

    public init(sampleRate: Double, seed: UInt64, tone: Float = Tone.standard) {
        self.sampleRate = sampleRate
        randomState = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
        setTone(tone)
    }

    /// Changes the tone without a click: only the filter's coefficients move,
    /// never its current output. Loudness (RMS) stays the same.
    public mutating func setTone(_ tone: Float) {
        let a = exp(-2 * Double.pi * Tone.cornerFrequency(for: tone) / sampleRate)
        leak = Float(a)
        // Uniform noise in -1...1 has a variance of 1/3.
        inputGain = Float(Double(Self.targetRMS) * (3 * (1 - a * a)).squareRoot())
    }

    public mutating func next() -> Float {
        // xorshift64
        randomState ^= randomState << 13
        randomState ^= randomState >> 7
        randomState ^= randomState << 17
        let white = Float(Int32(truncatingIfNeeded: randomState >> 32)) / 2_147_483_648
        level = leak * level + inputGain * white
        return Self.softLimit(level)
    }

    /// Leaves normal samples alone and rounds off rare peaks, always within -1...1.
    static func softLimit(_ x: Float) -> Float {
        let knee: Float = 0.8
        let size = abs(x)
        guard size > knee else { return x }
        let over = (size - knee) / (1 - knee)
        let limited = knee + (1 - knee) * (over / (1 + over))
        return x < 0 ? -limited : limited
    }
}

/// Tone runs from 0 (deepest) to 1 (brightest).
public enum Tone {
    public static let standard: Float = 0.25

    /// The frequency below which the noise stops getting louder. Raising it moves
    /// energy up to where phone and tablet speakers can play it.
    static func cornerFrequency(for tone: Float) -> Double {
        let t = Double(min(max(tone, 0), 1))
        return 15 * pow(400.0 / 15.0, t)
    }
}

/// A linear fade between silence and full level, one step per sample.
public struct Fade {
    public private(set) var gain: Float = 0
    private let step: Float

    public init(sampleRate: Double, seconds: Double) {
        step = Float(1 / (sampleRate * seconds))
    }

    public mutating func next(on: Bool) -> Float {
        gain = on ? min(1, gain + step) : max(0, gain - step)
        return gain * gain // Sounds more even than a straight line.
    }
}
