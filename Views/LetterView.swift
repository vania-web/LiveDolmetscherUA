import PhotosUI
import SwiftUI
import UIKit
import VisionKit

private struct LetterBlock: Identifiable {
    let id = UUID()
    let source: String
    var translation = ""
}

/// Photograph a letter and read it in Ukrainian. Images and texts are not saved.
struct LetterView: View {
    @EnvironmentObject private var model: InterpreterViewModel
    @EnvironmentObject private var settings: AppSettings

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var blocks: [LetterBlock] = []
    @State private var message: String?
    @State private var isWorking = false
    @State private var isScanning = false
    @State private var job: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(Strings.letterLanguage, selection: $settings.language) {
                        ForEach(SourceLanguage.allCases) { language in
                            Text(Strings.languageName(language)).tag(language)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.isRunning)
                    if VNDocumentCameraViewController.isSupported {
                        Button(Strings.scanLetter, systemImage: "doc.viewfinder") { isScanning = true }
                    }
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 5, matching: .images) {
                        Label(Strings.choosePhoto, systemImage: "photo")
                    }
                } footer: {
                    Text(Strings.letterFooter)
                }
                if isWorking {
                    ProgressView(Strings.letterWorking)
                }
                if let message {
                    Text(message)
                        .foregroundStyle(Theme.warning)
                }
                ForEach(blocks) { block in
                    Section {
                        Text(block.translation.isEmpty ? "…" : block.translation)
                            .font(.body.weight(.semibold))
                            .textSelection(.enabled)
                        Text(block.source)
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                            .textSelection(.enabled)
                    }
                }
                if !blocks.isEmpty {
                    Section {
                        ShareLink(item: blocks.map(\.translation).joined(separator: "\n\n"))
                        Button(Strings.clearLetter, role: .destructive, action: clear)
                    }
                }
            }
            .navigationTitle(Strings.tabLetter)
        }
        .fullScreenCover(isPresented: $isScanning) {
            DocumentScanner { images in process { images } }
                .ignoresSafeArea()
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            pickerItems = []
            process { await Self.load(items) }
        }
    }

    private static func load(_ items: [PhotosPickerItem]) async -> [UIImage] {
        var images: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                images.append(image)
            }
        }
        return images
    }

    private func clear() {
        job?.cancel()
        blocks = []
        message = nil
        isWorking = false
    }

    private func process(_ images: @escaping () async -> [UIImage]) {
        clear()
        let language = settings.language
        isWorking = true
        job = Task {
            defer {
                if !Task.isCancelled { isWorking = false }
            }
            let pages = await images()
            let paragraphs = (try? await DocumentTextRecognizer.paragraphs(in: pages, language: language)) ?? []
            guard !Task.isCancelled else { return }
            guard !paragraphs.isEmpty else {
                message = Strings.letterNoText
                return
            }
            blocks = paragraphs.map { LetterBlock(source: $0) }
            for index in blocks.indices {
                do {
                    let translated = try await TranslationBroker.shared.translate(
                        blocks[index].source, direction: .listening(language)
                    )
                    guard !Task.isCancelled else { return }
                    blocks[index].translation = translated
                } catch {
                    if !Task.isCancelled { message = Strings.message(for: .translationFailed) }
                    return
                }
            }
        }
    }
}

/// The system document camera: it finds the page edges and straightens the photo.
private struct DocumentScanner: UIViewControllerRepresentable {
    let onScan: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let parent: DocumentScanner

        init(_ parent: DocumentScanner) {
            self.parent = parent
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan
        ) {
            let images = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            parent.dismiss()
            parent.onScan(images)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController, didFailWithError error: Error
        ) {
            parent.dismiss()
        }
    }
}
