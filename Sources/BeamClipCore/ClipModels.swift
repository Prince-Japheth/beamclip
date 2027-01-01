import AppKit
import Foundation
import ImageIO
import Vision

public enum ClipItemKind: String, Codable, Sendable {
    case text
    case image
    case file
}

public enum ClipSearchMode: String, Codable, CaseIterable, Sendable {
    case exact = "Exact"
    case fuzzy = "Fuzzy"
    case regex = "Regular expressions"
}

public enum ClipSortMode: String, Codable, CaseIterable, Sendable {
    case lastCopy = "Time of last copy"
    case firstCopy = "Time of first copy"
    case copyCount = "Number of copies"
}

public enum ClipPopupPosition: String, Codable, CaseIterable, Sendable {
    case cursor = "Cursor"
    case screenCenter = "Screen center"
    case windowCenter = "Window center"
    case statusItem = "Status item"
}

public enum ClipPinPosition: String, Codable, CaseIterable, Sendable {
    case top = "Top"
    case bottom = "Bottom"
}

public enum ClipHighlightStyle: String, Codable, CaseIterable, Sendable {
    case bold = "Bold"
    case italic = "Italic"
    case underline = "Underline"
}

public enum ClipSearchVisibility: String, Codable, CaseIterable, Sendable {
    case always = "Always"
    case whileSearching = "While searching"
}

public struct BeamClipSettings: Codable, Sendable, Equatable {
    // General (matches user's exact Maccy screenshot defaults)
    public var launchAtLogin: Bool = true
    public var checkUpdatesAutomatically: Bool = false
    public var openHotkey: String = "⇧⌘C"
    public var pinHotkey: String = "⌥P"
    public var deleteHotkey: String = "⌥⌫"
    public var previewHotkey: String = "⌃Space"
    public var searchMode: ClipSearchMode = .exact
    public var pasteAutomatically: Bool = false
    public var pasteWithoutFormatting: Bool = false

    // Storage
    public var saveFiles: Bool = true
    public var saveImages: Bool = true
    public var saveText: Bool = true
    public var maxHistorySize: Int = 200
    public var sortBy: ClipSortMode = .lastCopy

    // Appearance
    public var popupAt: ClipPopupPosition = .cursor
    public var pinTo: ClipPinPosition = .top
    public var imageHeight: Double = 40
    public var openPreviewAutomatically: Bool = true
    public var previewDelayMs: Int = 1500
    public var highlightMatches: ClipHighlightStyle = .bold
    public var showSpecialSymbols: Bool = true
    public var showMenuIcon: Bool = true
    public var showRecentCopyNextToMenuIcon: Bool = true
    public var showSearchField: ClipSearchVisibility = .always
    public var showTitleBeforeSearchField: Bool = true
    public var showApplicationIcons: Bool = false
    public var showHexColorSwatch: Bool = true
    public var showFooter: Bool = true

    // OCR
    public var ocrEnabled: Bool = true

    // Ignore
    public var ignoredApps: [String] = []
    public var ignoredPasteboardTypes: [String] = []
    public var ignoredRegexes: [String] = []
    public var ignoreAllExceptListed: Bool = false

    // Advanced
    public var turnOff: Bool = false
    public var clearHistoryOnQuit: Bool = false
    public var clearSystemClipboardOnQuit: Bool = false

    public init() {}
}

public struct ClipItem: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let kind: ClipItemKind
    public var text: String?
    public var customTitle: String?
    public var pinKey: String?
    public let filePaths: [String]
    public let imageFileName: String?
    public var ocrText: String?
    public var isPinned: Bool
    public let createdAt: Date
    public var lastCopiedAt: Date
    public var copyCount: Int
    public let sourceApp: String?

    public init(
        id: UUID = UUID(),
        kind: ClipItemKind,
        text: String? = nil,
        customTitle: String? = nil,
        pinKey: String? = nil,
        filePaths: [String] = [],
        imageFileName: String? = nil,
        ocrText: String? = nil,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        lastCopiedAt: Date = Date(),
        copyCount: Int = 1,
        sourceApp: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.customTitle = customTitle
        self.pinKey = pinKey
        self.filePaths = filePaths
        self.imageFileName = imageFileName
        self.ocrText = ocrText
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.lastCopiedAt = lastCopiedAt
        self.copyCount = copyCount
        self.sourceApp = sourceApp
    }

    public var displayTitle: String {
        if let custom = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        switch kind {
        case .text:
            let cleaned = String((text ?? "").prefix(500)).trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "(Empty text)" : String(cleaned.prefix(120))
        case .image:
            if let ocr = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty {
                return String(ocr.replacingOccurrences(of: "\n", with: " ").prefix(90))
            }
            return "Image"
        case .file:
            return filePaths.first.map { ($0 as NSString).lastPathComponent } ?? "Copied File"
        }
    }

    public func matches(query: String, mode: ClipSearchMode) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        let haystack = [
            customTitle ?? "",
            text ?? "",
            ocrText ?? "",
            filePaths.joined(separator: " "),
            sourceApp ?? ""
        ].joined(separator: " ")

        switch mode {
        case .exact:
            return haystack.localizedCaseInsensitiveContains(q)
        case .fuzzy:
            let tokens = q.lowercased().split(separator: " ").map(String.init)
            let lower = haystack.lowercased()
            return tokens.allSatisfy { lower.contains($0) }
        case .regex:
            return haystack.range(of: q, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }
}

public enum VisionOCR {
    /// Extracts readable text from an image using Apple Vision (`VNRecognizeTextRequest`).
    /// Uses thread-safe `CGImageSource` downsampled to 2048px so 12MP web/Slack images OCR fast.
    /// Falls back from `.accurate` to `.fast` if Neural Engine / E5RT throws on macOS 27.
    nonisolated public static func extractText(from imageData: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            return nil
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        for level in [VNRequestTextRecognitionLevel.accurate, .fast] {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = level
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty {
                    return joined
                }
            } catch {
                continue
            }
        }
        return nil
    }
}
