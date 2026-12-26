import BrownTownCore
import Foundation
import os

/// The last few hundredths of a second of the noise, for the sky to draw.
final class SoundWindow: @unchecked Sendable {
    private static let size = StaticSky.window
    private let lock = OSAllocatedUnfairLock()
    // Only the audio thread touches these two and `next`.
    private let left = SoundWindow.makeBuffer()
    private let right = SoundWindow.makeBuffer()
    private var next = 0
    // The lock guards these.
    private let sharedLeft = SoundWindow.makeBuffer()
    private let sharedRight = SoundWindow.makeBuffer()

    deinit {
        for buffer in [left, right, sharedLeft, sharedRight] { buffer.deallocate() }
    }

    func add(_ l: Float, _ r: Float) {
        left[next] = l
        right[next] = r
        next = (next + 1) % Self.size
    }

    /// Call once per buffer. If the screen is reading, it skips a turn rather than wait.
    func publish() {
        guard lock.lockIfAvailable() else { return }
        Self.copy(left, from: next, to: sharedLeft)
        Self.copy(right, from: next, to: sharedRight)
        lock.unlock()
    }

    /// Oldest first.
    func read(_ l: inout [Float], _ r: inout [Float]) {
        lock.lock()
        defer { lock.unlock() }
        for i in 0 ..< Self.size {
            l[i] = sharedLeft[i]
            r[i] = sharedRight[i]
        }
    }

    private static func copy(_ ring: UnsafeMutablePointer<Float>, from start: Int, to: UnsafeMutablePointer<Float>) {
        to.update(from: ring + start, count: size - start)
        (to + (size - start)).update(from: ring, count: start)
    }

    private static func makeBuffer() -> UnsafeMutablePointer<Float> {
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: size)
        buffer.initialize(repeating: 0, count: size)
        return buffer
    }
}
