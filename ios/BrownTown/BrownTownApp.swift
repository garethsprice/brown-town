import SwiftUI

@main
struct BrownTownApp: App {
    @StateObject private var player = Player.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(player)
                .preferredColorScheme(.dark)
        }
    }
}
