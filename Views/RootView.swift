import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var model: InterpreterViewModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var launchRequests = LaunchRequests.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var didLaunch = false

    var body: some View {
        TabView {
            MainView()
                .tabItem { Label(Strings.tabTranslate, systemImage: "waveform") }
            LetterView()
                .tabItem { Label(Strings.tabLetter, systemImage: "doc.text.viewfinder") }
            HistoryView()
                .tabItem { Label(Strings.tabHistory, systemImage: "clock") }
            SettingsView()
                .tabItem { Label(Strings.tabSettings, systemImage: "gearshape") }
        }
        .tint(Theme.accent)
        .sheet(isPresented: onboardingBinding) {
            OnboardingView()
                .interactiveDismissDisabled()
        }
        .alert(item: $model.alert) { alert in
            makeAlert(alert)
        }
        .onAppear {
            guard !didLaunch else { return }
            didLaunch = true
            model.autoStartIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            model.appBecameActive()
            consumeStartRequest()
        }
        .onChange(of: launchRequests.startRequested) { _, _ in
            consumeStartRequest()
        }
    }

    private var onboardingBinding: Binding<Bool> {
        Binding(get: { !settings.didOnboard }, set: { settings.didOnboard = !$0 })
    }

    /// A Shortcut may arrive before the app is active; recording needs the foreground.
    private func consumeStartRequest() {
        guard launchRequests.startRequested, scenePhase == .active else { return }
        launchRequests.startRequested = false
        Task { await model.start() }
    }

    private func makeAlert(_ alert: AppAlert) -> Alert {
        switch alert {
        case .microphoneDenied:
            return settingsAlert(Strings.micDeniedTitle, Strings.micDeniedText)
        case .speechDenied:
            return settingsAlert(Strings.speechDeniedTitle, Strings.speechDeniedText)
        case .message(let text):
            return Alert(
                title: Text(Strings.errorTitle), message: Text(text), dismissButton: .default(Text(Strings.ok))
            )
        }
    }

    private func settingsAlert(_ title: String, _ message: String) -> Alert {
        Alert(
            title: Text(title),
            message: Text(message),
            primaryButton: .default(Text(Strings.openSettings)) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            },
            secondaryButton: .cancel(Text(Strings.cancel))
        )
    }
}
