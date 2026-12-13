import SwiftUI

@main
struct LiveDolmetscherApp: App {
    @StateObject private var model = InterpreterViewModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.settings)
                .environmentObject(model.history)
                .environmentObject(model.connection)
                .translationHost()
                .preferredColorScheme(.dark)
        }
    }
}
