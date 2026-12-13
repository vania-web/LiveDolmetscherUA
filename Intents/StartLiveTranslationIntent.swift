import AppIntents
import Combine

/// Hand-off from Shortcuts and Siri to the running UI.
@MainActor
final class LaunchRequests: ObservableObject {
    static let shared = LaunchRequests()

    @Published var startRequested = false
}

/// "Почати синхронний переклад" — can be used in a Personal Automation
/// that runs when the AirPods connect.
struct StartLiveTranslationIntent: AppIntent {
    static var title: LocalizedStringResource = "Почати синхронний переклад"
    static var description = IntentDescription("Відкриває LiveDolmetscher UA і починає переклад з німецької.")
    /// Recording can only be started while the app is in the foreground.
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LaunchRequests.shared.startRequested = true
        return .result()
    }
}

struct LiveDolmetscherShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartLiveTranslationIntent(),
            phrases: [
                "Почати синхронний переклад у \(.applicationName)",
                "Почати переклад у \(.applicationName)"
            ],
            shortTitle: "Почати переклад",
            systemImageName: "airpodspro"
        )
    }
}
