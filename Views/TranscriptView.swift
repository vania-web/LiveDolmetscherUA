import SwiftUI
import UIKit

struct TranscriptView: View {
    let entries: [TranscriptEntry]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if entries.isEmpty {
                    VStack(spacing: 12) {
                        Text(Strings.emptyTranscript)
                        Text(Strings.stemTip)
                            .font(.footnote)
                    }
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.muted)
                    .padding(.vertical, 32)
                    .frame(maxWidth: .infinity)
                } else {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(entries) { entry in
                            TranscriptRow(entry: entry)
                        }
                        Color.clear
                            .frame(height: 1)
                            .id("bottom")
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .onChange(of: entries) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
    }
}

struct TranscriptRow: View {
    let entry: TranscriptEntry
    @State private var bigText: BigText?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            line(tag: entry.direction.sourceTag, text: entry.source, font: .subheadline, color: Theme.muted)
            line(
                tag: entry.direction.targetTag, text: entry.translation, font: .title2.weight(.semibold),
                color: entry.direction.isReply ? Theme.accent : .white
            )
            if entry.direction.isReply, !entry.translation.isEmpty {
                Button(Strings.showBig, systemImage: "textformat.size") {
                    bigText = BigText(text: entry.translation)
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.bordered)
                .padding(.leading, 30)
            }
        }
        .fullScreenCover(item: $bigText) { BigTextView(text: $0.text) }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button {
                UIPasteboard.general.string = "\(entry.source)\n\(entry.translation)"
            } label: {
                Label(Strings.copy, systemImage: "doc.on.doc")
            }
        }
    }

    private func line(tag: String, text: String, font: Font, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(tag)
                .font(.caption2.weight(.bold))
                .foregroundStyle(Theme.muted)
                .frame(width: 22, alignment: .leading)
            Text(text.isEmpty ? "…" : text)
                .font(font)
                .foregroundStyle(color)
                .textSelection(.enabled)
        }
    }
}
