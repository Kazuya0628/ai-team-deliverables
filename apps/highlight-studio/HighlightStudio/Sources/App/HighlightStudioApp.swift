import SwiftUI

/// アプリエントリポイント。WindowGroup で ContentView を1枚出すだけ。
@main
struct HighlightStudioApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
                .environmentObject(appState.player)
                .frame(minWidth: 1240, minHeight: 780)
        }
    }
}
