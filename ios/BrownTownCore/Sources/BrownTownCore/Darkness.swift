/// Decides whether a room is dark from the screen's brightness, which follows the room
/// when auto-brightness is on. Apps can't read an iPhone's light sensor directly.
/// The gap between the limits stops it flickering at the edge.
public struct Darkness {
    public private(set) var isDark = true

    static let darkBelow = 0.30
    static let lightAbove = 0.42

    public init() {}

    /// `brightness` is 0 to 1 and `hour` 0 to 23. Late at night it's always dark,
    /// so a phone with a fixed, bright screen doesn't light up the bedroom.
    @discardableResult
    public mutating func update(brightness: Double, hour: Int) -> Bool {
        let isLate = hour >= 21 || hour < 6
        isDark = isLate || (isDark ? brightness < Self.lightAbove : brightness < Self.darkBelow)
        return isDark
    }
}
