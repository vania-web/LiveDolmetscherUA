import SwiftUI

/// A reply typed in Ukrainian, for moments when speaking is inconvenient.
struct TypedReplyView: View {
    @EnvironmentObject private var model: InterpreterViewModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var input = ""
    @State private var translation = ""
    @State private var errorText: String?
    @State private var isWorking = false
    @State private var bigText: BigText?
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(Strings.typedPlaceholder, text: $input, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($isFocused)
                }
                Section {
                    Button {
                        Task { await translate() }
                    } label: {
                        HStack {
                            Text(Strings.translateAction)
                            Spacer()
                            if isWorking { ProgressView() }
                        }
                    }
                    .disabled(trimmed.isEmpty || isWorking)
                } footer: {
                    if let errorText {
                        Text(errorText)
                            .foregroundStyle(Theme.warning)
                    }
                }
                if !translation.isEmpty {
                    Section(Strings.languageName(settings.language)) {
                        Text(translation)
                            .font(.title2.weight(.semibold))
                            .textSelection(.enabled)
                        Button(Strings.speakAloud, systemImage: "speaker.wave.2.fill") {
                            isFocused = false
                            model.speak(reply: translation)
                        }
                        Button(Strings.showBig, systemImage: "textformat.size") {
                            isFocused = false
                            bigText = BigText(text: translation)
                        }
                    }
                }
            }
            .navigationTitle(Strings.typedTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Strings.done) { dismiss() }
                }
            }
        }
        .onAppear { isFocused = true }
        .fullScreenCover(item: $bigText) { BigTextView(text: $0.text) }
    }

    private var trimmed: String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func translate() async {
        let source = trimmed
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        do {
            let result = try await TranslationBroker.shared.translate(source, direction: .reply(settings.language))
            translation = result
            model.record(typed: source, translation: result)
        } catch {
            errorText = Strings.message(for: .translationFailed)
        }
    }
}
