package com.garethsprice.browntown

/**
 * The last few hundredths of a second of the noise, for the sky to draw.
 * The audio thread writes and the screen reads, without locks: a torn read is
 * only a slightly different picture of noise.
 */
object SoundWindow {
    const val SIZE = 2048
    private val left = FloatArray(SIZE)
    private val right = FloatArray(SIZE)
    @Volatile private var next = 0

    fun add(l: Float, r: Float) {
        val i = next
        left[i] = l
        right[i] = r
        next = (i + 1) % SIZE
    }

    /** Oldest first. */
    fun copyInto(l: FloatArray, r: FloatArray) {
        val start = next
        for (i in 0 until SIZE) {
            l[i] = left[(start + i) % SIZE]
            r[i] = right[(start + i) % SIZE]
        }
    }
}
