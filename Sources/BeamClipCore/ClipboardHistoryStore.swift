import AppKit
import Foundation

/// Persistent clipboard history store with automatic NSPasteboard polling, pinning,
/// background Vision OCR for copied images, and instant multi-token search.
@MainActor
public final class ClipboardHistoryStore: ObservableObject {
    @Published public private(set) var items: [ClipItem] = []
    @Published public var searchQuery: String = ""
    @Published public var maxItems: Int = 200
    @Published public var ocrEnabled: Bool = true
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
        let t = Timer(timeInterval: 0.45, repeats: true) { [weak self] _ in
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

    public func copyOCRText(of item: ClipItem) {
        guard let ocr = item.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty else { return }
        let pb = NSPasteboard.general
        suppressNextCapture = true
        pb.clearContents()
        pb.setString(ocr, forType: .string)
        lastChangeCount = pb.changeCount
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

        // Files
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let paths = urls.map(\.path)
            if items.first?.kind == .file && items.first?.filePaths == paths { return }
            prepend(ClipItem(kind: .file, filePaths: paths, sourceApp: sourceName))
            return
        }

        // Images (with automatic Vision OCR in the background)
        if let imgData = pb.data(forType: .png) ?? pb.data(forType: .tiff),
           let nsImage = NSImage(data: imgData),
           let tiff = nsImage.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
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
            return
        }

        // Text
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

    private func prepend(_ item: ClipItem) {
        items.insert(item, at: 0)
        // Trim oldest unpinned items beyond maxItems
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
