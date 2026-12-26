import Foundation

/// The stars, and the static they turn into while the noise plays.
///
/// Works the way a television does: a noisy signal scanned over the picture. The signal
/// is what's playing, the left ear across and the right ear down, slowed until it drifts.
/// Deeper noise makes bigger clouds, brighter noise finer ones.
public struct StaticSky {
    /// How many samples of sound it draws from.
    public static let window = 2_048

    public struct Grain {
        public let x, y, size: Double
        public let isStar: Bool
        public let phase: Double
        /// How much sound falls on it, about 0 to 1.
        public fileprivate(set) var level = 0.0
        var sparkle = 0.0
        var nextSparkle = 0.0
    }

    public private(set) var grains: [Grain] = []
    private var width = 0.0
    private var height = 0.0
    private var left = [Float](repeating: 0, count: window)
    private var right = [Float](repeating: 0, count: window)
    private var age = Double.infinity
    private var sampledTone = 0.0
    private var time = 0.0

    public init() {}

    /// Scatters the grains again if the size changed.
    public mutating func fit(width: Double, height: Double) {
        guard width != self.width || height != self.height else { return }
        self.width = width
        self.height = height
        var random = SeededRandom(state: 77)
        func next() -> Double { .random(in: 0 ..< 1, using: &random) }
        let gap = 9.0
        grains = []
        for row in 0 ... Int(height * 0.62 / gap) {
            for column in 0 ... Int(width / gap) {
                grains.append(Grain(
                    x: (Double(column) + next()) * gap, y: (Double(row) + next()) * gap,
                    size: 0.6 + next() * next() * 1.3, isStar: next() < 0.04, phase: next() * 6.3
                ))
            }
        }
    }

    /// `listen` fills in the latest sound, left then right. It's only called when needed.
    public mutating func step(
        seconds: Double, tone: Double, isStill: Bool, listen: (inout [Float], inout [Float]) -> Void
    ) {
        time += seconds
        age += seconds
        // With Reduce Motion the pattern only changes when the tone does.
        if age == .infinity || (age > 7 && !isStill) || (abs(tone - sampledTone) > 0.02 && age > 0.3) {
            listen(&left, &right)
            sampledTone = tone
            age = 0
        }
        let drift = isStill ? 0 : age * 9
        let follow = isStill ? 1 : 1 - exp(-seconds * 1.8)
        for i in grains.indices {
            let x = grains[i].x
            let y = grains[i].y
            let l = Self.mirrored(left, at: (x + 0.4 * y + drift) * 2)
            let r = Self.mirrored(right, at: (y - 0.3 * x + 130 + drift) * 2)
            let loudness = (l + r) / (1.41 * Double(BrownNoiseGenerator.targetRMS))
            let sound = min(max(loudness * 0.5 + 0.5, 0.1), 1)
            if !isStill, time > grains[i].nextSparkle {
                grains[i].sparkle = .random(in: 0 ..< 1)
                grains[i].nextSparkle = time + .random(in: 0.15 ..< 0.75)
            }
            grains[i].level += (sound * (0.55 + 0.75 * grains[i].sparkle) - grains[i].level) * follow
        }
    }

    private static func mirrored(_ samples: [Float], at position: Double) -> Double {
        let i = abs(Int(position)) % (2 * samples.count - 2)
        return Double(samples[i < samples.count ? i : 2 * samples.count - 2 - i])
    }
}

/// The same stars every time.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        // splitmix64
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
