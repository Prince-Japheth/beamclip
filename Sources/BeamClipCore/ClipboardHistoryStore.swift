import AppKit
import ApplicationServices
import Foundation
import ServiceManagement

/// Persistent clipboard history store with full Maccy-compatible settings, robust screenshot capture,
/// pinning with custom hotkeys, background Vision OCR, and instant search.
@MainActor
public final class ClipboardHistoryStore: ObservableObject {
    @Published public private(set) var items: [ClipItem] = [] {
        didSet { cachedFilteredItems = nil }
    }
    private var cachedFilteredItems: [ClipItem]?
    @Published public private(set) var menuBarRecentTitle: String?
    @Published public var settings: BeamClipSettings = BeamClipSettings() {
        didSet {
            cachedFilteredItems = nil
            if oldValue.openPreviewAutomatically != settings.openPreviewAutomatically {
                showPreviewPane = settings.openPreviewAutomatically
            }
            if oldValue.launchAtLogin != settings.launchAtLogin {
                Self.applyLaunchAtLogin(enabled: settings.launchAtLogin)
            }
            saveSettings()
            refreshMenuBarTitle()
        }
    }
    @Published public var searchQuery: String = "" {
        didSet { cachedFilteredItems = nil }
    }
    @Published public var showPreviewPane: Bool = true
    @Published public var statusHint: String?

    public let storageDir: URL
    private let imagesDir: URL
    private let historyFile: URL
    private let settingsFile: URL
    private var timer: Timer?
    private let pasteboard: NSPasteboard
    private let frontmostApp: () -> SourceApp
    private var lastFrontBundleId: String?
    private var lastChangeCount: Int
    /// A clip we refused. Data arriving late on the same change must be refused too.
    private var blockedChangeCount: Int?
    private var pendingChangeCount: Int?
    private var pendingRetries: Int = 0
    private var lastCapturedHadImage: Bool = false

    struct SourceApp {
        var bundleId: String?
        var name: String?
    }

    public convenience init(appFolderName: String = "BeamClip", monitorPasteboard: Bool = true) {
        self.init(
            storageDir: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent(appFolderName, isDirectory: true),
            monitorPasteboard: monitorPasteboard,
            pasteboard: .general,
            frontmostApp: {
                let app = NSWorkspace.shared.frontmostApplication
                return SourceApp(bundleId: app?.bundleIdentifier, name: app?.localizedName)
            }
        )
    }

    init(
        storageDir base: URL,
        monitorPasteboard: Bool,
        pasteboard: NSPasteboard,
        frontmostApp: @escaping () -> SourceApp
    ) {
        self.pasteboard = pasteboard
        self.frontmostApp = frontmostApp
        self.lastChangeCount = pasteboard.changeCount
        self.storageDir = base
        self.imagesDir = base.appendingPathComponent("images", isDirectory: true)
        self.historyFile = base.appendingPathComponent("history.json")
        self.settingsFile = base.appendingPathComponent("settings.json")
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        loadSettings()
        showPreviewPane = settings.openPreviewAutomatically
        if monitorPasteboard && Bundle.main.bundlePath.hasSuffix(".app") {
            Self.applyLaunchAtLogin(enabled: settings.launchAtLogin)
        }
        loadHistory()
        refreshMenuBarTitle()
        if monitorPasteboard {
            captureCurrentImageIfMissing()
            lastCapturedHadImage = hasDeclaredImageType(pasteboard)
            startMonitoring()
        }
    }

    /// Reloads persisted clipboard history and settings from disk (useful when shared with standalone BeamClip).
    public func reloadFromDisk() {
        loadSettings()
        loadHistory()
        refreshMenuBarTitle()
    }

    /// If the user already copied a web image before relaunching, capture it once if it isn't saved yet.
    private func captureCurrentImageIfMissing() {
        guard settings.saveImages, !settings.turnOff else { return }
        let pb = pasteboard
        let source = frontmostApp()
        guard !shouldIgnoreClip(on: pb, from: source) else {
            blockedChangeCount = pb.changeCount
            return
        }
        guard hasDeclaredImageType(pb), let png = extractPNGData(from: pb) else { return }
        let alreadyHaveSameSize = items.prefix(10).contains { item in
            guard item.kind == .image, let url = imageURL(for: item),
                  let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? Int else { return false }
            return size == png.count
        }
        if !alreadyHaveSameSize {
            logDiag("startup rescue captured image bytes=\(png.count)")
            saveCapturedImage(png: png, sourceName: source.name)
        }
    }

    private func logDiag(_ msg: String) {
        let logURL = storageDir.appendingPathComponent("capture.log")
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(msg)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logURL.path),
               let fh = try? FileHandle(forWritingTo: logURL) {
                fh.seekToEndOfFile()
                fh.write(data)
                try? fh.close()
            } else {
                try? data.write(to: logURL)
            }
        }
    }

    /// Filtered and sorted history. Cached because views read it many times per
    /// render, and searching/sorting megabytes of text each time stalls the UI.
    public var filteredItems: [ClipItem] {
        if let cachedFilteredItems { return cachedFilteredItems }
        let result = computeFilteredItems()
        cachedFilteredItems = result
        return result
    }

    private func computeFilteredItems() -> [ClipItem] {
        let matching = items.filter { $0.matches(query: searchQuery, mode: settings.searchMode) }
        return matching.sorted { a, b in
            if a.isPinned != b.isPinned {
                return settings.pinTo == .top ? (a.isPinned && !b.isPinned) : (!a.isPinned && b.isPinned)
            }
            switch settings.sortBy {
            case .lastCopy: return a.lastCopiedAt > b.lastCopiedAt
            case .firstCopy: return a.createdAt < b.createdAt
            case .copyCount: return a.copyCount > b.copyCount
            }
        }
    }

    public var recentCopyTitle: String? {
        menuBarRecentTitle
    }

    public var mostRecentItemID: UUID? {
        items.max(by: { $0.lastCopiedAt < $1.lastCopiedAt })?.id
    }

    private func refreshMenuBarTitle() {
        guard settings.showRecentCopyNextToMenuIcon,
              let latest = items.max(by: { $0.lastCopiedAt < $1.lastCopiedAt }) else {
            menuBarRecentTitle = nil
            return
        }
        let raw: String
        if latest.kind == .image {
            if let ocr = latest.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty {
                raw = ocr.replacingOccurrences(of: "\n", with: " ")
            } else {
                raw = "Image"
            }
        } else {
            raw = latest.displayTitle.replacingOccurrences(of: "\n", with: " ")
        }
        menuBarRecentTitle = raw.count > 22 ? String(raw.prefix(22)) + "…" : raw
    }

    public var storageBytesString: String {
        let fm = FileManager.default
        var total: Int64 = 0
        if let attrs = try? fm.attributesOfItem(atPath: historyFile.path), let s = attrs[.size] as? Int64 {
            total += s
        }
        if let files = try? fm.contentsOfDirectory(at: imagesDir, includingPropertiesForKeys: [.fileSizeKey]) {
            for f in files {
                if let vals = try? f.resourceValues(forKeys: [.fileSizeKey]), let s = vals.fileSize {
                    total += Int64(s)
                }
            }
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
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
        if !items[idx].isPinned {
            items[idx].pinKey = nil
        }
        refreshMenuBarTitle()
        saveHistory()
    }

    public func updatePin(id: UUID, key: String?, title: String?, content: String?) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].pinKey = key?.isEmpty == true ? nil : key
        items[idx].customTitle = title?.isEmpty == true ? nil : title
        if let content { items[idx].text = content }
        saveHistory()
    }

    public func delete(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
        if let name = item.imageFileName {
            try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
        }
        refreshMenuBarTitle()
        saveHistory()
    }

    public func clearUnpinned() {
        let removed = items.filter { !$0.isPinned }
        for item in removed {
            if let name = item.imageFileName {
                try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
            }
        }
        items.removeAll { !$0.isPinned }
        refreshMenuBarTitle()
        saveHistory()
    }

    public func handleQuit() {
        if settings.clearHistoryOnQuit {
            clearUnpinned()
        }
        if settings.clearSystemClipboardOnQuit {
            pasteboard.clearContents()
        }
        NSApp.terminate(nil)
    }

    public func copyItem(_ item: ClipItem, forcePaste: Bool = false) {
        let pb = pasteboard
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
        pendingChangeCount = nil
        pendingRetries = 0
        lastCapturedHadImage = (item.kind == .image)
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            let now = Date()
            items[idx].lastCopiedAt = now
            items[idx].copyCount += 1
            let moved = items.remove(at: idx)
            items.insert(moved, at: 0)
            refreshMenuBarTitle()
            saveHistory()
        }
        if forcePaste || settings.pasteAutomatically {
            synthesizePaste()
        }
    }

    /// Extracts (if needed), copies, and optionally pastes the OCR text from an image item.
    @discardableResult
    public func copyAndPasteOCRText(of item: ClipItem, pasteAfter: Bool = true) -> String? {
        var textToCopy = item.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines)
        if (textToCopy == nil || textToCopy?.isEmpty == true),
           item.kind == .image,
           let url = imageURL(for: item),
           let data = try? Data(contentsOf: url) {
            textToCopy = VisionOCR.extractText(from: data)
            if let extracted = textToCopy, !extracted.isEmpty,
               let idx = items.firstIndex(where: { $0.id == item.id }) {
                items[idx].ocrText = extracted
                refreshMenuBarTitle()
                saveHistory()
            }
        }
        guard let text = textToCopy, !text.isEmpty else {
            statusHint = "No text found in image"
            return nil
        }
        let pb = pasteboard
        pb.clearContents()
        pb.setString(text, forType: .string)
        lastChangeCount = pb.changeCount
        pendingChangeCount = nil
        pendingRetries = 0
        lastCapturedHadImage = false
        refreshMenuBarTitle()
        statusHint = "Copied OCR text"
        if pasteAfter {
            synthesizePaste()
        }
        return text
    }

    private func synthesizePaste() {
        guard AXIsProcessTrusted() else { return }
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

    private func hasDeclaredImageType(_ pb: NSPasteboard) -> Bool {
        let imageTypeNames: Set<String> = [
            NSPasteboard.PasteboardType.png.rawValue,
            "Apple PNG pasteboard type",
            NSPasteboard.PasteboardType.tiff.rawValue,
            "NeXT TIFF v4.0 pasteboard type",
            "public.jpeg",
            "public.heic",
            "org.webmproject.webp",
            "public.webp",
            "com.apple.pict"
        ]
        if let types = pb.types?.map(\.rawValue), types.contains(where: { imageTypeNames.contains($0) }) {
            return true
        }
        if let items = pb.pasteboardItems {
            for item in items where item.types.contains(where: { imageTypeNames.contains($0.rawValue) }) {
                return true
            }
        }
        return false
    }

    private func extractPNGData(from pb: NSPasteboard) -> Data? {
        let pngTypes: [NSPasteboard.PasteboardType] = [
            .png,
            NSPasteboard.PasteboardType("Apple PNG pasteboard type")
        ]
        for type in pngTypes {
            if let png = pb.data(forType: type), !png.isEmpty {
                return png
            }
        }
        if let items = pb.pasteboardItems {
            for item in items {
                for type in pngTypes {
                    if let png = item.data(forType: type), !png.isEmpty {
                        return png
                    }
                }
            }
        }
        let imageTypes: [NSPasteboard.PasteboardType] = [
            .tiff,
            NSPasteboard.PasteboardType("NeXT TIFF v4.0 pasteboard type"),
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.heic"),
            NSPasteboard.PasteboardType("org.webmproject.webp"),
            NSPasteboard.PasteboardType("public.webp"),
            NSPasteboard.PasteboardType("com.apple.pict")
        ]
        for type in imageTypes {
            if let raw = pb.data(forType: type), !raw.isEmpty,
               let img = NSImage(data: raw),
               let png = Self.pngData(from: img) {
                return png
            }
        }
        if let items = pb.pasteboardItems {
            for item in items {
                for type in imageTypes {
                    if let raw = item.data(forType: type), !raw.isEmpty,
                       let img = NSImage(data: raw),
                       let png = Self.pngData(from: img) {
                        return png
                    }
                }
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

    private func shouldIgnoreApp(_ bundleId: String?) -> Bool {
        guard let bid = bundleId, !bid.isEmpty else {
            // An unknown app isn't on the allow list.
            return settings.ignoreAllExceptListed
        }
        if settings.ignoreAllExceptListed {
            return !settings.ignoredApps.contains(bid)
        }
        return settings.ignoredApps.contains(bid)
    }

    /// The one check every capture path goes through. Built-in rules come first so no setting can bypass them.
    private func shouldIgnoreClip(on pb: NSPasteboard, from source: SourceApp) -> Bool {
        let types = Set((pb.types ?? []).map(\.rawValue))
            .union((pb.pasteboardItems ?? []).flatMap { $0.types.map(\.rawValue) })
        // The previous front app counts too: you can copy a password and switch away between two checks.
        return SecretClipFilter.isMarkedSecret(types)
            || SecretClipFilter.isPasswordApp(source.bundleId)
            || SecretClipFilter.isPasswordApp(lastFrontBundleId)
            || shouldIgnoreApp(source.bundleId)
            || !types.isDisjoint(with: settings.ignoredPasteboardTypes)
    }

    func checkPasteboard() {
        let frontApp = frontmostApp()
        defer { lastFrontBundleId = frontApp.bundleId }
        let pb = pasteboard
        let currentCount = pb.changeCount
        let types = pb.types?.map(\.rawValue) ?? []
        let hasItems = !(pb.pasteboardItems ?? []).isEmpty
        let hasImg = hasDeclaredImageType(pb)

        let isNewCount = currentCount != lastChangeCount
        let lateImageArrived = !isNewCount && !lastCapturedHadImage && settings.saveImages && hasImg
        guard isNewCount || lateImageArrived else { return }
        guard currentCount != blockedChangeCount else { return }

        if settings.turnOff {
            lastChangeCount = currentCount
            lastCapturedHadImage = hasImg
            pendingChangeCount = nil
            pendingRetries = 0
            return
        }

        if shouldIgnoreClip(on: pb, from: frontApp) {
            blockedChangeCount = currentCount
            lastChangeCount = currentCount
            lastCapturedHadImage = hasImg
            pendingChangeCount = nil
            pendingRetries = 0
            return
        }
        let sourceName = frontApp.name

        // 0. Chromium/Slack calls clearContents() first (changeCount bumps with types=[]),
        // then asynchronously writes PNG data onto the same changeCount. Wait for it!
        if isNewCount && types.isEmpty && !hasItems {
            if pendingChangeCount != currentCount {
                pendingChangeCount = currentCount
                pendingRetries = 1
                logDiag("deferred empty pasteboard changeCount=\(currentCount)")
                return
            }
            if pendingRetries < 45 {
                pendingRetries += 1
                return
            }
            logDiag("gave up empty pasteboard changeCount=\(currentCount)")
            lastChangeCount = currentCount
            lastCapturedHadImage = false
            pendingChangeCount = nil
            pendingRetries = 0
            return
        }

        // 1. Images (including screenshots, lazy Chromium/Slack data providers & late-arriving images)
        if settings.saveImages, hasImg {
            if let png = extractPNGData(from: pb) {
                lastChangeCount = currentCount
                lastCapturedHadImage = true
                pendingChangeCount = nil
                pendingRetries = 0
                logDiag("captured image changeCount=\(currentCount) bytes=\(png.count) src=\(sourceName ?? "nil")")
                saveCapturedImage(png: png, sourceName: sourceName)
                return
            }
            if pendingChangeCount != currentCount {
                pendingChangeCount = currentCount
                pendingRetries = 1
                logDiag("deferred lazy image changeCount=\(currentCount) types=\(types)")
                return
            }
            if pendingRetries < 45 {
                pendingRetries += 1
                return
            }
            logDiag("gave up lazy image changeCount=\(currentCount) after 45 retries")
            pendingChangeCount = nil
            pendingRetries = 0
        }

        guard isNewCount else { return }
        lastChangeCount = currentCount
        lastCapturedHadImage = false
        pendingChangeCount = nil
        pendingRetries = 0
        logDiag("changeCount=\(currentCount) types=\(types) hasImg=\(hasImg)")

        // 2. Files
        if settings.saveFiles,
           let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let paths = urls.map(\.path)
            if items.first?.kind == .file && items.first?.filePaths == paths { return }
            let firstExt = urls.first?.pathExtension.lowercased() ?? ""
            let isImageFile = ["png", "jpg", "jpeg", "webp", "heic", "tiff"].contains(firstExt)
            if isImageFile, settings.saveImages,
               let url = urls.first,
               let raw = try? Data(contentsOf: url),
               let img = NSImage(data: raw),
               let png = Self.pngData(from: img) {
                saveCapturedImage(png: png, sourceName: sourceName)
                return
            }
            prepend(ClipItem(kind: .file, filePaths: paths, sourceApp: sourceName))
            return
        }

        // 3. Text
        if settings.saveText, let text = pb.string(forType: .string) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            for pattern in settings.ignoredRegexes where !pattern.isEmpty {
                if text.range(of: pattern, options: .regularExpression) != nil {
                    return
                }
            }
            if let existing = items.firstIndex(where: { $0.kind == .text && $0.text == text }) {
                var moved = items.remove(at: existing)
                moved.lastCopiedAt = Date()
                moved.copyCount += 1
                items.insert(moved, at: 0)
                refreshMenuBarTitle()
                saveHistory()
                return
            }
            prepend(ClipItem(kind: .text, text: text, sourceApp: sourceName))
        }
    }

    private func saveCapturedImage(png: Data, sourceName: String?) {
        let fileName = "\(UUID().uuidString.lowercased()).png"
        let dest = imagesDir.appendingPathComponent(fileName)
        do {
            try png.write(to: dest, options: .atomic)
        } catch {
            logDiag("FAILED writing image \(fileName): \(error.localizedDescription)")
            return
        }
        let item = ClipItem(kind: .image, imageFileName: fileName, sourceApp: sourceName)
        prepend(item)
        logDiag("SAVED image \(fileName) bytes=\(png.count) totalItems=\(items.count)")
        if settings.ocrEnabled {
            let itemId = item.id
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let extracted = VisionOCR.extractText(from: png)
                guard let extracted, !extracted.isEmpty else { return }
                Task { @MainActor [weak self] in
                    guard let self, let idx = self.items.firstIndex(where: { $0.id == itemId }) else { return }
                    self.items[idx].ocrText = extracted
                    self.refreshMenuBarTitle()
                    self.saveHistory()
                }
            }
        }
    }

    private func prepend(_ item: ClipItem) {
        var entry = item
        entry.lastCopiedAt = Date()
        items.insert(entry, at: 0)
        var unpinnedCount = 0
        items = items.filter { entry in
            if entry.isPinned { return true }
            unpinnedCount += 1
            if unpinnedCount <= settings.maxHistorySize { return true }
            if let name = entry.imageFileName {
                try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
            }
            return false
        }
        refreshMenuBarTitle()
        saveHistory()
    }

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyFile),
              let decoded = try? JSONDecoder().decode([ClipItem].self, from: data) else { return }
        self.items = decoded
        refreshMenuBarTitle()
    }

    private func saveHistory() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: historyFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyFile.path)
    }

    private func loadSettings() {
        guard let data = try? Data(contentsOf: settingsFile),
              let decoded = try? JSONDecoder().decode(BeamClipSettings.self, from: data) else { return }
        self.settings = decoded
    }

    private func saveSettings() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        try? data.write(to: settingsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settingsFile.path)
    }

    public static func applyLaunchAtLogin(enabled: Bool) {
        if Bundle.main.bundlePath.hasSuffix(".app") {
            let service = SMAppService.mainApp
            do {
                if enabled {
                    if service.status != .enabled {
                        try service.register()
                    }
                } else {
                    if service.status == .enabled {
                        try service.unregister()
                    }
                }
            } catch {
                // Fallback handled by LaunchAgent below
            }
        }
        let agentsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        let plistURL = agentsDir.appendingPathComponent("com.beamlink.beamclip.plist")
        if enabled {
            try? FileManager.default.createDirectory(at: agentsDir, withIntermediateDirectories: true)
            let appExec = "/Applications/BeamClip.app/Contents/MacOS/BeamClip"
            let plist: [String: Any] = [
                "Label": "com.beamlink.beamclip",
                "ProgramArguments": [appExec],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: plistURL, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: plistURL)
        }
    }
}
