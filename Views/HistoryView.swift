import SwiftUI
import UIKit

struct HistoryView: View {
    @EnvironmentObject private var history: HistoryStore
    @State private var query = ""
    @State private var confirmsDeleteAll = false

    var body: some View {
        NavigationStack {
            Group {
                if history.sessions.isEmpty {
                    ContentUnavailableView(Strings.noHistory, systemImage: "clock")
                } else {
                    list
                }
            }
            .navigationTitle(Strings.tabHistory)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        confirmsDeleteAll = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(history.sessions.isEmpty)
                    .accessibilityLabel(Strings.deleteAll)
                }
            }
            .confirmationDialog(Strings.deleteAll, isPresented: $confirmsDeleteAll, titleVisibility: .visible) {
                Button(Strings.deleteAll, role: .destructive) { history.deleteAll() }
                Button(Strings.cancel, role: .cancel) {}
            }
        }
    }

    private var list: some View {
        let results = history.search(query)
        return List {
            ForEach(results) { session in
                NavigationLink {
                    SessionDetailView(session: session)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.headline)
                        Text("\(session.engine.badge) · \(Strings.contextName(session.context))")
                            .font(.caption)
                            .foregroundStyle(Theme.accent)
                        Text(session.preview)
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                    }
                }
                .swipeActions {
                    Button(Strings.delete, role: .destructive) { history.delete(id: session.id) }
                }
            }
        }
        .searchable(text: $query, prompt: Strings.search)
    }
}

private struct SessionDetailView: View {
    let session: InterpreterSession

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(session.entries) { entry in
                    TranscriptRow(entry: entry)
                }
            }
            .padding()
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(session.startedAt.formatted(date: .abbreviated, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = session.exportText
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .accessibilityLabel(Strings.copy)
                ShareLink(item: session.exportText) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel(Strings.share)
            }
        }
    }
}
