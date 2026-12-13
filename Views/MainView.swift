import SwiftUI

struct MainView: View {
    @EnvironmentObject private var model: InterpreterViewModel
    @State private var showsTypedReply = false

    var body: some View {
        VStack(spacing: 12) {
            StatusCard()
            LanguagePicker()
            if let banner = model.banner {
                BannerView(text: banner) { model.banner = nil }
            }
            WaveformView(levels: model.audio.levels)
                .frame(height: 64)
                .cardStyle()
            TranscriptView(entries: model.entries)
            HStack(spacing: 10) {
                ReplyButton()
                typedReplyButton
            }
            primaryButton
        }
        .sheet(isPresented: $showsTypedReply) { TypedReplyView() }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.background.ignoresSafeArea())
    }

    private var typedReplyButton: some View {
        Button {
            showsTypedReply = true
        } label: {
            Image(systemName: "keyboard")
                .font(.title3)
                .frame(width: 60, height: 60)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .accessibilityLabel(Strings.typedTitle)
    }

    private var primaryButton: some View {
        HStack(spacing: 10) {
            Button(action: model.toggle) {
                Label(primaryTitle, systemImage: primaryIcon)
                    .font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .foregroundStyle(model.isRunning ? Color.white : Theme.background)
                    .background(primaryColor, in: Capsule())
            }
            if model.phase == .paused || model.phase == .interrupted {
                Button(action: model.stop) {
                    Image(systemName: "stop.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 64, height: 64)
                        .background(Theme.danger.opacity(0.85), in: Circle())
                }
                .accessibilityLabel(Strings.stop)
            }
        }
    }

    private var primaryTitle: String {
        switch model.phase {
        case .idle: return Strings.listen
        case .paused, .interrupted: return Strings.resume
        default: return Strings.stop
        }
    }

    private var primaryIcon: String {
        switch model.phase {
        case .idle: return "mic.fill"
        case .paused, .interrupted: return "play.fill"
        default: return "stop.fill"
        }
    }

    private var primaryColor: Color {
        switch model.phase {
        case .idle, .paused, .interrupted: return model.isRunning ? Theme.accent.opacity(0.45) : Theme.accent
        default: return Theme.danger.opacity(0.85)
        }
    }
}

/// The language can only be changed while the translation is stopped.
private struct LanguagePicker: View {
    @EnvironmentObject private var model: InterpreterViewModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Picker(Strings.languageSection, selection: $settings.language) {
            ForEach(SourceLanguage.allCases) { language in
                Text(Strings.languageName(language)).tag(language)
            }
        }
        .pickerStyle(.segmented)
        .disabled(model.isRunning)
    }
}

private struct StatusCard: View {
    @EnvironmentObject private var model: InterpreterViewModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var connection: AirPodsConnectionManager

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(connection.route.hasHeadphones ? Theme.accent : Theme.warning)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 8)
                RoutePickerButton()
                    .frame(width: 44, height: 44)
            }
            HStack(spacing: 8) {
                Text((model.activeEngine ?? settings.engine).badge)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Theme.accent.opacity(0.18), in: Capsule())
                    .foregroundStyle(Theme.accent)
                if let latency = model.latencyMilliseconds {
                    Text("~\(latency) мс")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 4)
                Text(status)
                    .font(.caption)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(model.phase == .listening ? Theme.accent : Theme.muted)
            }
        }
        .cardStyle()
    }

    private var icon: String {
        if connection.route.isAirPods { return "airpodspro" }
        return connection.route.hasHeadphones ? "headphones" : "exclamationmark.triangle"
    }

    private var title: String {
        if connection.route.isAirPods { return Strings.airPodsConnected }
        return connection.route.hasHeadphones ? Strings.headphonesConnected : Strings.connectAirPods
    }

    private var subtitle: String {
        guard connection.route.hasHeadphones else { return Strings.phoneSpeaker }
        let microphone = connection.route.usesHeadsetMic ? Strings.routeHeadsetMic : Strings.routePhoneMic
        return "\(connection.route.deviceName) · \(microphone)"
    }

    private var status: String {
        switch model.phase {
        case .idle: return Strings.statusIdle
        case .starting: return Strings.statusConnecting
        case .listening: return Strings.statusListening(settings.language)
        case .paused: return Strings.statusPaused
        case .reconnecting: return Strings.statusReconnecting
        case .interrupted: return Strings.statusInterrupted
        case .replyRecording: return Strings.replyRecording
        case .replyProcessing: return Strings.replyProcessing(settings.language)
        }
    }
}

private struct BannerView: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Theme.warning)
            Text(text)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .foregroundStyle(Theme.muted)
            }
        }
        .cardStyle()
    }
}

private struct ReplyButton: View {
    @EnvironmentObject private var model: InterpreterViewModel
    @EnvironmentObject private var settings: AppSettings
    @GestureState private var isPressed = false

    var body: some View {
        VStack(spacing: 3) {
            Label(Strings.replyHold(settings.language), systemImage: "mic.and.signal.meter")
                .font(.headline)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            model.phase == .replyRecording ? Theme.danger.opacity(0.5) : Theme.card,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.accent.opacity(0.4), lineWidth: 1)
        )
        .opacity(model.canReply ? 1 : 0.45)
        .contentShape(Rectangle())
        // `GestureState` also resets when iOS cancels the touch, so recording cannot get stuck.
        .gesture(DragGesture(minimumDistance: 0).updating($isPressed) { _, state, _ in state = true })
        .onChange(of: isPressed) { _, pressed in
            if pressed {
                model.beginReply()
            } else {
                model.endReply()
            }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            if model.phase == .replyRecording {
                model.endReply()
            } else {
                model.beginReply()
            }
        }
    }

    private var caption: String {
        switch model.phase {
        case .replyRecording: return Strings.replyRecording
        case .replyProcessing: return Strings.replyProcessing(settings.language)
        default: return model.canReply ? Strings.replyHint : Strings.replyNeedsSession
        }
    }
}
