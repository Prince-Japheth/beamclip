import AppKit
import Foundation
import Vision

public enum ClipItemKind: String, Codable, Sendable {
    case text
    case image
    case file
}

public struct ClipItem: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let kind: ClipItemKind
    public let text: String?
    public let filePaths: [String]
    public let imageFileName: String?
    public var ocrText: String?
    public var isPinned: Bool
    public let createdAt: Date
    public let sourceApp: String?

    public init(
        id: UUID = UUID(),
        kind: ClipItemKind,
        text: String? = nil,
        filePaths: [String] = [],
        imageFileName: String? = nil,
        ocrText: String? = nil,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        sourceApp: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.filePaths = filePaths
        self.imageFileName = imageFileName
        self.ocrText = ocrText
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.sourceApp = sourceApp
    }

    public var displayTitle: String {
        switch kind {
        case .text:
            let cleaned = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "(Empty text)" : String(cleaned.prefix(120))
        case .image:
            if let ocr = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty {
                return "Image • \(String(ocr.prefix(90)))"
            }
            return "Copied Image"
        case .file:
            return filePaths.first.map { ($0 as NSString).lastPathComponent } ?? "Copied File"
        }
    }

    public func matches(query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        let tokens = q.split(separator: " ").map(String.init)
        let haystack = [
            text ?? "",
            ocrText ?? "",
            filePaths.joined(separator: " "),
            sourceApp ?? ""
        ].joined(separator: " ").lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }
}

public enum VisionOCR {
    /// Extracts readable text from an image using Apple Vision (`VNRecognizeTextRequest`).
    nonisolated public static func extractText(from imageData: Data) -> String? {
        guard let nsImage = NSImage(data: imageData),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        } catch {
            return nil
        }
    }
}
