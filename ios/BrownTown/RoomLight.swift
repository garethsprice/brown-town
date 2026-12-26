import BrownTownCore
import UIKit

/// Keeps track of whether the room is dark, so the screen doesn't light it up.
@MainActor
final class RoomLight: ObservableObject {
    @Published private(set) var isDark = true
    private var darkness = Darkness()

    init() {
        update()
        for name in [UIScreen.brightnessDidChangeNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
    }

    private func update() {
        #if DEBUG
        // UI tests choose the room with `-RoomLight dark` or `-RoomLight light`.
        if let room = UserDefaults.standard.string(forKey: "RoomLight") {
            isDark = room == "dark"
            return
        }
        #endif
        let hour = Calendar.current.component(.hour, from: Date())
        let nowDark = darkness.update(brightness: UIScreen.main.brightness, hour: hour)
        if nowDark != isDark { isDark = nowDark }
    }
}
