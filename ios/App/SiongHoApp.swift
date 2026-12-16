import SwiftUI
import UIKit

@main
struct SiongHoApp: App {
    @State private var app = AppModel()

    init() {
        // Menus and alerts are drawn in their own windows, which take their
        // colour from UIKit rather than from SwiftUI's tint.
        UIWindow.appearance().tintColor = Theme.uiAccent
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(app)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
                .task { await app.start() }
        }
    }
}
