import SwiftUI

@main
struct SiongHoApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(app)
                .tint(Theme.text)
                .task { await app.start() }
        }
    }
}
