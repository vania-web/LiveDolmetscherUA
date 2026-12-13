import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: InterpreterViewModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        NavigationStack {
            Form {
                if AppFeatures.cloudTranslation {
                    APIKeySection()
                }
                engineSection
                Section {
                    Toggle(Strings.autoStart, isOn: $settings.autoStartOnAirPods)
                } header: {
                    Text(Strings.autoStartSection)
                } footer: {
                    Text(Strings.autoStartFooter)
                }
                Section {
                    Picker(Strings.micSection, selection: $settings.micMode) {
                        Text(Strings.micTable).tag(MicMode.table)
                        Text(Strings.micPocket).tag(MicMode.pocket)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text(Strings.micSection)
                } footer: {
                    Text(Strings.micFooter)
                }
                Section(Strings.speed) {
                    HStack {
                        Slider(value: $settings.playbackSpeed, in: AppSettings.speedRange, step: 0.05)
                        Text(String(format: "%.2f×", settings.playbackSpeed))
                            .monospacedDigit()
                    }
                }
                Section {
                    Picker(Strings.contextSection, selection: $settings.context) {
                        ForEach(ContextHint.allCases) { hint in
                            Text(Strings.contextName(hint)).tag(hint)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text(Strings.contextSection)
                } footer: {
                    if model.isRunning {
                        Text(Strings.restartNote)
                    }
                }
            }
            .navigationTitle(Strings.tabSettings)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var engineSection: some View {
        Section {
            if AppFeatures.cloudTranslation {
                Picker(Strings.engineSection, selection: $settings.engine) {
                    Text(Strings.engineRealtime).tag(EngineKind.realtime)
                    Text(Strings.engineOffline).tag(EngineKind.offline)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Toggle(Strings.autoFallback, isOn: $settings.autoFallbackToOffline)
            }
            if #available(iOS 18.0, *) {
                OfflinePackagesRow()
            }
        } header: {
            Text(AppFeatures.cloudTranslation ? Strings.engineSection : Strings.packagesSection)
        } footer: {
            Text(AppFeatures.cloudTranslation ? Strings.engineFooter : Strings.packagesFooter)
        }
    }
}

/// Downloads the language packs and asks for speech permission ahead of time,
/// so that the offline engine works later without a connection.
private struct OfflinePackagesRow: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var isWorking = false
    @State private var result: String?

    var body: some View {
        Button {
            Task { await prepare() }
        } label: {
            HStack {
                Text(isWorking ? Strings.preparingOffline : Strings.prepareOffline)
                Spacer()
                if isWorking { ProgressView() }
            }
        }
        .disabled(isWorking)
        .onChange(of: settings.language) { _, _ in result = nil }
        if let result {
            Text(result)
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
    }

    private func prepare() async {
        isWorking = true
        defer { isWorking = false }
        guard await OfflineInterpreterEngine.requestSpeechPermission() else {
            result = Strings.speechDeniedText
            return
        }
        do {
            try await TranslationBroker.shared.prepare(.listening(settings.language))
            try await TranslationBroker.shared.prepare(.reply(settings.language))
            result = Strings.offlineReady
        } catch {
            result = Strings.message(for: .translationFailed)
        }
    }
}

private struct APIKeySection: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var input = ""
    @State private var hasStoredKey = KeychainStore().read() != nil
    @State private var isTesting = false
    @State private var result: String?

    var body: some View {
        Section {
            SecureField(Strings.apiKeyPlaceholder, text: $input)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(Strings.saveKey, action: save)
                .disabled(trimmed.isEmpty)
            if hasStoredKey {
                Label(Strings.apiKeySaved, systemImage: "checkmark.seal.fill")
                    .foregroundStyle(Theme.accent)
                Button {
                    Task { await test() }
                } label: {
                    HStack {
                        Text(Strings.testConnection)
                        Spacer()
                        if isTesting { ProgressView() }
                    }
                }
                .disabled(isTesting)
                Button(Strings.removeKey, role: .destructive) {
                    KeychainStore().delete()
                    hasStoredKey = false
                    result = nil
                }
            }
            LabeledContent(Strings.modelName) {
                TextField(AppSettings.defaultRealtimeModel, text: $settings.realtimeModel)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if let result {
                Text(result)
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
        } header: {
            Text(Strings.apiKeySection)
        }
    }

    private var trimmed: String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        do {
            try KeychainStore().save(trimmed)
            hasStoredKey = true
            input = ""
            result = nil
        } catch {
            result = Strings.errorTitle
        }
    }

    private func test() async {
        isTesting = true
        defer { isTesting = false }
        let error = await OpenAIREST.testConnection(
            apiKey: KeychainStore().read() ?? "", model: settings.effectiveRealtimeModel
        )
        result = error.map(Strings.message(for:)) ?? Strings.testOK
    }
}
