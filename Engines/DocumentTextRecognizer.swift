import UIKit
import Vision

/// Reads printed text from photos of letters and documents, on the device.
enum DocumentTextRecognizer {
    struct Line {
        let text: String
        /// Vision coordinates: 0...1 with the origin at the bottom left.
        let box: CGRect
    }

    static func paragraphs(in images: [UIImage], language: SourceLanguage) async throws -> [String] {
        let pages = images.compactMap { image in
            image.cgImage.map { (image: $0, orientation: CGImagePropertyOrientation(image.imageOrientation)) }
        }
        return try await Task.detached(priority: .userInitiated) {
            try pages.flatMap { page in
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = [language.localeIdentifier]
                request.usesLanguageCorrection = true
                try VNImageRequestHandler(cgImage: page.image, orientation: page.orientation).perform([request])
                let lines = (request.results ?? []).compactMap { observation in
                    observation.topCandidates(1).first.map { Line(text: $0.string, box: observation.boundingBox) }
                }
                return paragraphs(from: lines)
            }
        }.value
    }

    /// Joins the lines of a sentence, so that the translator does not see it cut in pieces.
    static func paragraphs(from lines: [Line]) -> [String] {
        var result: [String] = []
        var previous: CGRect?
        for line in lines {
            let text = line.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            let height = line.box.height
            // A large gap starts a new paragraph, a large jump upwards a new column.
            let startsNew = previous.map { box in
                let gap = box.minY - line.box.maxY
                return gap > height * 0.8 || gap < -height * 2
            } ?? true
            if startsNew || result.isEmpty {
                result.append(text)
            } else if result[result.count - 1].hasSuffix("-"), text.first?.isLowercase == true {
                result[result.count - 1].removeLast()
                result[result.count - 1] += text
            } else {
                result[result.count - 1] += " " + text
            }
            previous = line.box
        }
        return result
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
