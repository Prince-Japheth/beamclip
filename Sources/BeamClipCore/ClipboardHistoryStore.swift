import AppKit
import ApplicationServices
import Foundation

/// Persistent clipboard history store with robust NSPasteboard monitoring (including screenshots
/// stored as PNG, TIFF, JPEG, NSImage objects, or image file URLs), pinning, background Vision OCR,
/// and instant multi-token search.
@MainActor
public final class ClipboardHistoryStore: ObservableObject {
    @Published public private(set) var items: [ClipItem] = []
    @Published public var searchQuery: String = ""
    @Published public var maxItems: Int = 200
    @Published public var ocrEnabled: Bool = true
    @Published public var showPreviewPane: Bool = false
    @Published public var statusHint: String?
    @Published public var ignoredBundleIDs: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess"
    ]

    public let storageDir: URL
    private let imagesDir: URL
    private let historyFile: URL
    private var timer: Timer?
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var suppressNextCapture = false

    public init(appFolderName: String = "BeamClip") {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent(appFolderName, isDirectory: true)
        self.storageDir = base
        self.imagesDir = base.appendingPathComponent("images", isDirectory: true)
        self.historyFile = base.appendingPathComponent("history.json")
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        load()
        startMonitoring()
    }

    public var filteredItems: [ClipItem] {
        let matching = items.filter { $0.matches(query: searchQuery) }
        return matching.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
            return a.createdAt > b.createdAt
        }
    }

    public func imageURL(for item: ClipItem) -> URL? {
        guard let name = item.imageFileName else { return nil }
        return imagesDir.appendingPathComponent(name)
    }

    public func startMonitoring() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkPasteboard()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        self.timer = t
    }

    public func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }

    public func togglePin(_ item: ClipItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].isPinned.toggle()
        save()
    }

    public func delete(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
        if let name = item.imageFileName {
            try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
        }
        save()
    }

    public func clearUnpinned() {
        let removed = items.filter { !$0.isPinned }
        for item in removed {
            if let name = item.imageFileName {
                try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
            }
        }
        items.removeAll { !$0.isPinned }
        save()
    }

    public func copyItem(_ item: ClipItem) {
        let pb = NSPasteboard.general
        suppressNextCapture = true
        pb.clearContents()
        switch item.kind {
        case .text:
            if let text = item.text {
                pb.setString(text, forType: .string)
            }
        case .file:
            let urls = item.filePaths.map { URL(fileURLWithPath: $0) } as [NSURL]
            pb.writeObjects(urls)
        case .image:
            if let url = imageURL(for: item), let image = NSImage(contentsOf: url) {
                pb.writeObjects([image])
            }
        }
        lastChangeCount = pb.changeCount
    }

    /// Copies the OCR text from an image item (or runs Vision OCR synchronously if not yet extracted),
    /// and attempts to paste it into the active app if Accessibility permission is granted.
    public func copyAndPasteOCRText(of item: ClipItem) {
        var textToCopy = item.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines)
        if (textToCopy == nil || textToCopy?.isEmpty == true),
           item.kind == .image,
           let url = imageURL(for: item),
           let data = try? Data(contentsOf: url) {
            textToCopy = VisionOCR.extractText(from: data)
            if let extracted = textToCopy, !extracted.isEmpty,
               let idx = items.firstIndex(where: { $0.id == item.id }) {
                items[idx].ocrText = extracted
                save()
            }
        }
        guard let text = textToCopy, !text.isEmpty else {
            statusHint = "No text found in image"
            return
        }
        let pb = NSPasteboard.general
        suppressNextCapture = true
        pb.clearContents()
        pb.setString(text, forType: .string)
        lastChangeCount = pb.changeCount
        statusHint = "Copied OCR text"
        // Synthesize Cmd+V into the previous active app if Accessibility is enabled
        if AXIsProcessTrusted() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                if let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
                   let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false) {
                    down.flags = .maskCommand
                    up.flags = .maskCommand
                    down.post(tap: .cghidEventTap)
                    up.post(tap: .cghidEventTap)
                }
            }
        }
    }

    private func extractPNGData(from pb: NSPasteboard) -> Data? {
        if let png = pb.data(forType: .png), !png.isEmpty {
            return png
        }
        let imageTypes: [NSPasteboard.PasteboardType] = [
            .tiff,
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.heic"),
            NSPasteboard.PasteboardType("com.apple.pict")
        ]
        for type in imageTypes {
            if let raw = pb.data(forType: type),
               let img = NSImage(data: raw),
               let png = Self.pngData(from: img) {
                return png
            }
        }
        if let objs = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let first = objs.first,
           let png = Self.pngData(from: first) {
            return png
        }
        return nil
    }

    private static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private func checkPasteboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount

        if suppressNextCapture {
            suppressNextCapture = false
            return
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        if let bid = frontApp?.bundleIdentifier, ignoredBundleIDs.contains(bid) {
            return
        }
        let sourceName = frontApp?.localizedName

        // 1. Check images FIRST (macOS screenshots put both image bytes and sometimes metadata/UTI types)
        if let png = extractPNGData(from: pb) {
            saveCapturedImage(png: png, sourceName: sourceName)
            return
        }

        // 2. Files (and if a file is an image, save a thumbnail + run Vision OCR on it too!)
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let paths = urls.map(\.path)
            if items.first?.kind == .file && items.first?.filePaths == paths { return }
            let firstExt = urls.first?.pathExtension.lowercased() ?? ""
            let isImageFile = ["png", "jpg", "jpeg", "webp", "heic", "tiff"].contains(firstExt)
            if isImageFile, let url = urls.first, let raw = try? Data(contentsOf: url),
               let img = NSImage(data: raw), let png = Self.pngData(from: img) {
                saveCapturedImage(png: png, sourceName: sourceName)
                return
            }
            prepend(ClipItem(kind: .file, filePaths: paths, sourceApp: sourceName))
            return
        }

        // 3. Text
        if let text = pb.string(forType: .string) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if let existing = items.firstIndex(where: { $0.kind == .text && $0.text == text }) {
                var moved = items.remove(at: existing)
                moved = ClipItem(
                    id: moved.id,
                    kind: .text,
                    text: moved.text,
                    isPinned: moved.isPinned,
                    createdAt: Date(),
                    sourceApp: sourceName
                )
                items.insert(moved, at: 0)
                save()
                return
            }
            prepend(ClipItem(kind: .text, text: text, sourceApp: sourceName))
        }
    }

    private func saveCapturedImage(png: Data, sourceName: String?) {
        let fileName = "\(UUID().uuidString.lowercased()).png"
        let dest = imagesDir.appendingPathComponent(fileName)
        guard (try? png.write(to: dest, options: .atomic)) != nil else { return }
        let item = ClipItem(kind: .image, imageFileName: fileName, sourceApp: sourceName)
        prepend(item)
        if ocrEnabled {
            let itemId = item.id
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let extracted = VisionOCR.extractText(from: png)
                guard let extracted, !extracted.isEmpty else { return }
                Task { @MainActor [weak self] in
                    guard let self, let idx = self.items.firstIndex(where: { $0.id == itemId }) else { return }
                    self.items[idx].ocrText = extracted
                    self.save()
                }
            }
        }
    }

    private func prepend(_ item: ClipItem) {
        items.insert(item, at: 0)
        var unpinnedCount = 0
        items = items.filter { entry in
            if entry.isPinned { return true }
            unpinnedCount += 1
            if unpinnedCount <= maxItems { return true }
            if let name = entry.imageFileName {
                try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
            }
            return false
        }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: historyFile),
              let decoded = try? JSONDecoder().decode([ClipItem].self, from: data) else { return }
        self.items = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: historyFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyFile.path)
    }
}
