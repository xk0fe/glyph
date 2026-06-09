import SwiftUI

@main
struct LocalScribeApp: App {
    @StateObject private var store = MeetingStore()
    @StateObject private var audioPlayback = AudioPlaybackController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(audioPlayback)
                .frame(minWidth: 1040, minHeight: 680)
        }
        .windowStyle(.titleBar)

        Settings {
            SettingsView()
                .environmentObject(store)
                .frame(width: 560)
        }
    }
}
