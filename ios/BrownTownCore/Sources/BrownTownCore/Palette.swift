/// A colour, 0 to 1 in sRGB. Written as a hex number, like 0xEBAB3E.
public struct RGB: Equatable, ExpressibleByIntegerLiteral {
    public var red, green, blue: Double

    public init(integerLiteral hex: Int) {
        red = Double(hex >> 16 & 255) / 255
        green = Double(hex >> 8 & 255) / 255
        blue = Double(hex & 255) / 255
    }

    public func mix(_ other: RGB, _ t: Double) -> RGB {
        var mixed = self
        mixed.red += (other.red - red) * t
        mixed.green += (other.green - green) * t
        mixed.blue += (other.blue - blue) * t
        return mixed
    }
}

/// Every colour on the screen. The tone slider, the time of day and the room's light mix them.
public struct Palette: Equatable {
    public var sky: [RGB]
    /// Far to near. The controls sit on the nearest.
    public var hills: [RGB]
    public var wall, roof, tree, window, moon, accent: RGB
    /// Text on the sky.
    public var ink: RGB
    /// The title once the town is asleep: still there, but the moon outshines it.
    public var quietInk: RGB { ink.mix(hills[0], 0.62) }
    /// Text on the nearest hill.
    public static let cream: RGB = 0xF5E3BE

    /// `tone` runs from deep chocolate to honey, and `night` from sunset to dark.
    /// `dusk` dims the sunset for a dark room.
    public static func of(tone: Double, night: Double, dusk: Double) -> Palette {
        let sunset = at(tone, day)
        let dark = at(tone, Palette.dark)
        return sunset.mix(duskOf(sunset, dark), dusk).mix(dark, night)
    }

    func mix(_ other: Palette, _ t: Double) -> Palette {
        Palette(
            sky: zip(sky, other.sky).map { $0.mix($1, t) },
            hills: zip(hills, other.hills).map { $0.mix($1, t) },
            wall: wall.mix(other.wall, t), roof: roof.mix(other.roof, t), tree: tree.mix(other.tree, t),
            window: window.mix(other.window, t), moon: moon.mix(other.moon, t),
            accent: accent.mix(other.accent, t), ink: ink.mix(other.ink, t)
        )
    }

    private static func at(_ tone: Double, _ stops: [Palette]) -> Palette {
        let middle = 0.4
        return tone < middle
            ? stops[0].mix(stops[1], tone / middle)
            : stops[1].mix(stops[2], (tone - middle) / (1 - middle))
    }

    private static func duskOf(_ sunset: Palette, _ dark: Palette) -> Palette {
        var dusk = sunset.mix(dark, 0.8)
        dusk.roof = dark.roof
        dusk.window = dark.window
        dusk.moon = sunset.accent.mix(dark.hills[0], 0.35) // A low ember of a sun.
        dusk.accent = dark.accent.mix(dark.hills[0], 0.2)
        dusk.ink = dark.ink.mix(dark.sky[0], 0.08)
        return dusk
    }

    // Each list is deepest, middle, brightest.
    private static let day = [
        Palette(
            sky: [0xD07A36, 0xC56C2D, 0xAE5525, 0x92411E], hills: [0x6B2817, 0x561F13, 0x421810, 0x2C100B],
            wall: 0xCDA684, roof: 0x230C08, tree: 0x4F4A24, window: 0xE08A35,
            moon: 0xF0D2A6, accent: 0xC8562A, ink: 0x1E0A05
        ),
        Palette(
            sky: [0xEBAB3E, 0xE69230, 0xDE7A22, 0xCB6020], hills: [0xA8431C, 0x8B3819, 0x683418, 0x462210],
            wall: 0xD9C09C, roof: 0x46220F, tree: 0x746C2E, window: 0xEBAB3E,
            moon: 0xF5E3BE, accent: 0xDE7A22, ink: 0x46220F
        ),
        Palette(
            sky: [0xFAD777, 0xF6C35A, 0xF0AC44, 0xE89636], hills: [0xD47F2C, 0xB56724, 0x8C4F1D, 0x623814],
            wall: 0xF6E4BC, roof: 0x6A3A14, tree: 0x97903C, window: 0xFFD366,
            moon: 0xFFF4D6, accent: 0xF2B03C, ink: 0x55300F
        ),
    ]

    private static let dark = [
        Palette(
            sky: [0x1D0B09, 0x260E0B, 0x31120E, 0x3E1711], hills: [0x4A1B13, 0x3A140F, 0x290E0B, 0x170706],
            wall: 0x52200F, roof: 0x140605, tree: 0x1C170A, window: 0xD87A30,
            moon: 0xE2A871, accent: 0xB84A24, ink: 0xF0D2B4
        ),
        Palette(
            sky: [0x2C150B, 0x34190D, 0x3F1E0F, 0x4C2411], hills: [0x5C2B14, 0x492210, 0x34180C, 0x200F08],
            wall: 0x73381A, roof: 0x1E0D07, tree: 0x261A0A, window: 0xEBAB3E,
            moon: 0xF0CD8C, accent: 0xDE7A22, ink: 0xF5E3BE
        ),
        Palette(
            sky: [0x44290F, 0x503112, 0x5F3B16, 0x71481A], hills: [0x84561F, 0x6B4418, 0x4D3011, 0x2E1C0A],
            wall: 0xA06A27, roof: 0x2B1909, tree: 0x3F360F, window: 0xFFD366,
            moon: 0xFFE9AE, accent: 0xF2B03C, ink: 0xFFF1CF
        ),
    ]
}
