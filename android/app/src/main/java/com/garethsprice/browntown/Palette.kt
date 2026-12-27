package com.garethsprice.browntown

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp

/** Every colour on the screen. The tone slider and the time of day mix them. */
class Palette(
    val sky: List<Color>,
    /** Far to near. The controls sit on the nearest. */
    val hills: List<Color>,
    val wall: Color,
    val roof: Color,
    val tree: Color,
    val window: Color,
    val moon: Color,
    val accent: Color,
    /** Text on the sky. */
    val ink: Color,
) {
    fun mix(other: Palette, t: Float) = Palette(
        sky.zip(other.sky) { a, b -> lerp(a, b, t) },
        hills.zip(other.hills) { a, b -> lerp(a, b, t) },
        lerp(wall, other.wall, t), lerp(roof, other.roof, t), lerp(tree, other.tree, t),
        lerp(window, other.window, t), lerp(moon, other.moon, t), lerp(accent, other.accent, t),
        lerp(ink, other.ink, t),
    )

    /** The title once the town is asleep: still there, but the moon outshines it. */
    val quietInk get() = lerp(ink, hills[0], 0.62f)

    companion object {
        /**
         * [tone] runs from deep chocolate to honey, and [night] from sunset to dark.
         * [dusk] dims the sunset for a dark room.
         */
        fun of(tone: Float, night: Float, dusk: Float): Palette {
            val sunset = at(tone, day)
            val dark = at(tone, dark)
            return sunset.mix(dusk(sunset, dark), dusk).mix(dark, night)
        }

        private fun dusk(sunset: Palette, dark: Palette): Palette {
            val base = sunset.mix(dark, 0.8f)
            return Palette(
                base.sky, base.hills, base.wall, dark.roof, base.tree, dark.window,
                moon = lerp(sunset.accent, dark.hills[0], 0.35f), // A low ember of a sun.
                accent = lerp(dark.accent, dark.hills[0], 0.2f), ink = lerp(dark.ink, dark.sky[0], 0.08f),
            )
        }

        private fun at(tone: Float, stops: List<Palette>): Palette =
            if (tone < MIDDLE) stops[0].mix(stops[1], tone / MIDDLE)
            else stops[1].mix(stops[2], (tone - MIDDLE) / (1 - MIDDLE))

        private const val MIDDLE = 0.4f

        private fun colors(vararg hex: Long) = hex.map { Color(0xFF000000 or it) }

        private fun palette(sky: List<Color>, hills: List<Color>, rest: List<Color>) =
            Palette(sky, hills, rest[0], rest[1], rest[2], rest[3], rest[4], rest[5], rest[6])

        // Deepest, middle and brightest. The last list is wall, roof, tree, window, moon, accent, ink.
        private val day = listOf(
            palette(
                colors(0xD07A36, 0xC56C2D, 0xAE5525, 0x92411E),
                colors(0x6B2817, 0x561F13, 0x421810, 0x2C100B),
                colors(0xCDA684, 0x230C08, 0x4F4A24, 0xE08A35, 0xF0D2A6, 0xC8562A, 0x1E0A05),
            ),
            palette(
                colors(0xEBAB3E, 0xE69230, 0xDE7A22, 0xCB6020),
                colors(0xA8431C, 0x8B3819, 0x683418, 0x462210),
                colors(0xD9C09C, 0x46220F, 0x746C2E, 0xEBAB3E, 0xF5E3BE, 0xDE7A22, 0x46220F),
            ),
            palette(
                colors(0xFAD777, 0xF6C35A, 0xF0AC44, 0xE89636),
                colors(0xD47F2C, 0xB56724, 0x8C4F1D, 0x623814),
                colors(0xF6E4BC, 0x6A3A14, 0x97903C, 0xFFD366, 0xFFF4D6, 0xF2B03C, 0x55300F),
            ),
        )
        private val dark = listOf(
            palette(
                colors(0x1D0B09, 0x260E0B, 0x31120E, 0x3E1711),
                colors(0x4A1B13, 0x3A140F, 0x290E0B, 0x170706),
                colors(0x52200F, 0x140605, 0x1C170A, 0xD87A30, 0xE2A871, 0xB84A24, 0xF0D2B4),
            ),
            palette(
                colors(0x2C150B, 0x34190D, 0x3F1E0F, 0x4C2411),
                colors(0x5C2B14, 0x492210, 0x34180C, 0x200F08),
                colors(0x73381A, 0x1E0D07, 0x261A0A, 0xEBAB3E, 0xF0CD8C, 0xDE7A22, 0xF5E3BE),
            ),
            palette(
                colors(0x44290F, 0x503112, 0x5F3B16, 0x71481A),
                colors(0x84561F, 0x6B4418, 0x4D3011, 0x2E1C0A),
                colors(0xA06A27, 0x2B1909, 0x3F360F, 0xFFD366, 0xFFE9AE, 0xF2B03C, 0xFFF1CF),
            ),
        )
    }
}
