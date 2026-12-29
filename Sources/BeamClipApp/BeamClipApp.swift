import AppKit
import BeamClipCore
import SwiftUI

@main
struct BeamClipApp: App {
    @StateObject private var store = ClipboardHistoryStore()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra {
            BeamClipPopoverView(
                store: store,
                onOpenPreferences: {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "preferences")
                },
                onOpenAbout: {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "about")
                }
            )
            .frame(width: store.showPreviewPane ? 580 : 350, height: 490)
        } label: {
            HStack(spacing: 4) {
                if store.settings.showMenuIcon {
                    Image(systemName: "paperclip")
                }
                if let recent = store.menuBarRecentTitle {
                    Text(recent)
                        .font(.caption)
                }
            }
            .id(store.menuBarRecentTitle ?? "")
        }
        .menuBarExtraStyle(.window)

        Window("BeamClip Preferences", id: "preferences") {
            BeamClipPreferencesView(store: store)
        }
        .windowResizability(.contentSize)

        Window("About BeamClip", id: "about") {
            BeamClipAboutView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

private struct BeamClipAboutView: View {
    var body: some View {
        ZStack {
            LiquidGlassBackground(cornerRadius: 22)
                .overlay(
                    RoundedRectangle(cornerRadius: 22)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
                )

            VStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(Color.white.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(Color.white.opacity(0.24), lineWidth: 0.75)
                        )
                        .frame(width: 68, height: 68)
                    Image(systemName: "paperclip")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Text("BeamClip")
                    .font(.title2.weight(.bold))

                Text("Version 1.0.0")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Link("GitHub", destination: URL(string: "https://github.com/Prince-Japheth/beamclip")!)
                    Text("|").foregroundStyle(.tertiary)
                    Link("BeamLink Mac", destination: URL(string: "https://github.com/Prince-Japheth/beamlink-macos")!)
                    Text("|").foregroundStyle(.tertiary)
                    Link("BeamLink Android", destination: URL(string: "https://github.com/Prince-Japheth/beamlink-android")!)
                }
                .font(.callout)

                Text("On-device Vision OCR clipboard manager.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)

                Text("Copyright © Prince Japheth")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 26)
        }
        .frame(width: 340, height: 270)
    }
}

/// Pure Liquid Glass behind-window blur (alphaValue = 1.0 required for live WindowServer compositing).
private struct LiquidGlassBackground: NSViewRepresentable {
    var cornerRadius: CGFloat = 14
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        v.alphaValue = 1.0
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .popover
        nsView.blendingMode = .behindWindow
        nsView.state = .active
        nsView.alphaValue = 1.0
    }
}

/// Maccy-inspired Liquid Glass clipboard popover with blue selection highlight, right-aligned
/// shortcuts, reliable NSEvent key monitor for ⇧⌘V OCR paste, AND visible OCR button fallback.
struct BeamClipPopoverView: View {
    @ObservedObject var store: ClipboardHistoryStore
    var onOpenPreferences: () -> Void
    var onOpenAbout: () -> Void

    @State private var selectedIndex: Int = 0
    @State private var hoveredID: UUID?
    @State private var keyMonitor: Any?
    @FocusState private var searchFocused: Bool

    private var visibleItems: [ClipItem] {
        store.filteredItems
    }

    private var selectedItem: ClipItem? {
        guard selectedIndex >= 0 && selectedIndex < visibleItems.count else { return visibleItems.first }
        return visibleItems[selectedIndex]
    }

    var body: some View {
        ZStack {
            LiquidGlassBackground()

            VStack(spacing: 0) {
                // Header
                if store.settings.showSearchField == .always || !store.searchQuery.isEmpty {
                    HStack(spacing: 8) {
                        if store.settings.showTitleBeforeSearchField {
                            Text("BeamClip")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        TextField("type to search...", text: $store.searchQuery)
                            .textFieldStyle(.plain)
                            .font(.callout)
                            .focused($searchFocused)

                        if !store.searchQuery.isEmpty {
                            Button {
                                store.searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            store.showPreviewPane.toggle()
                        } label: {
                            Image(systemName: "sidebar.right")
                                .font(.callout)
                                .foregroundStyle(store.showPreviewPane ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Toggle preview (⌃Space)")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)

                    Divider().opacity(0.45)
                }

                // Inline status toast (e.g. "Copied OCR text")
                if let hint = store.statusHint {
                    Text(hint)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.vertical, 4)
                }

                HStack(spacing: 0) {
                    if visibleItems.isEmpty {
                        ContentUnavailableView(
                            store.searchQuery.isEmpty ? "Clipboard Empty" : "No Matches",
                            systemImage: store.searchQuery.isEmpty ? "doc.on.clipboard" : "magnifyingglass",
                            description: Text(store.searchQuery.isEmpty ? "Copy text, files, or screenshots." : "No match for “\(store.searchQuery)”.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 1) {
                                ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                                    let isSelected = index == selectedIndex || hoveredID == item.id
                                    if index > 0 && visibleItems[index - 1].isPinned != item.isPinned {
                                        Divider()
                                            .opacity(0.35)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 3)
                                    }
                                    MaccyRow(
                                        item: item,
                                        imageURL: store.imageURL(for: item),
                                        imageHeight: store.settings.imageHeight,
                                        showSpecialSymbols: store.settings.showSpecialSymbols,
                                        shortcutLabel: shortcutHint(for: index, item: item),
                                        isSelected: isSelected,
                                        onCopyOCR: item.kind == .image ? {
                                            store.copyAndPasteOCRText(of: item, pasteAfter: true)
                                        } : nil
                                    )
                                    .onHover { inside in
                                        if inside {
                                            hoveredID = item.id
                                            selectedIndex = index
                                        }
                                    }
                                    .onTapGesture {
                                        selectedIndex = index
                                        store.copyItem(item)
                                    }
                                    .contextMenu {
                                        Button("Copy") { store.copyItem(item) }
                                        Button("Copy & Paste") { store.copyItem(item, forcePaste: true) }
                                        if item.kind == .image {
                                            Button("Copy & Paste OCR Text (⇧⌘V)") {
                                                store.copyAndPasteOCRText(of: item, pasteAfter: true)
                                            }
                                            Button("Copy OCR Text Only") {
                                                store.copyAndPasteOCRText(of: item, pasteAfter: false)
                                            }
                                        }
                                        Button(item.isPinned ? "Unpin (⌥P)" : "Pin (⌥P)") {
                                            store.togglePin(item)
                                        }
                                        Divider()
                                        Button("Delete (⌥⌫)", role: .destructive) {
                                            store.delete(item)
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    // Preview pane with visible non-shortcut OCR button
                    if store.showPreviewPane, let item = selectedItem {
                        Divider().opacity(0.45)
                        VStack(alignment: .leading, spacing: 10) {
                            if item.kind == .image, let url = store.imageURL(for: item), let img = NSImage(contentsOf: url) {
                                Image(nsImage: img)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: .infinity, maxHeight: 190)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))

                                Button("Paste OCR Text") {
                                    store.copyAndPasteOCRText(of: item, pasteAfter: true)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                if let ocr = item.ocrText, !ocr.isEmpty {
                                    Text("EXTRACTED TEXT")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    ScrollView {
                                        Text(ocr)
                                            .font(.caption)
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                } else {
                                    Text("Click “Paste OCR Text” to extract text from this image.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                ScrollView {
                                    Text(item.text ?? item.filePaths.joined(separator: "\n"))
                                        .font(.caption)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            Spacer()
                            HStack {
                                if let app = item.sourceApp {
                                    Text(app)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(item.isPinned ? "Unpin" : "Pin") {
                                    store.togglePin(item)
                                }
                                .controlSize(.mini)
                            }
                        }
                        .padding(12)
                        .frame(width: 225)
                    }
                }

                if store.settings.showFooter {
                    Divider().opacity(0.45)
                    VStack(spacing: 1) {
                        MaccyMenuRow(title: "Clear all", shortcut: "⌥⌘⌫") {
                            store.clearUnpinned()
                        }
                        MaccyMenuRow(title: "Preferences...", shortcut: "⌘,") {
                            onOpenPreferences()
                        }
                        MaccyMenuRow(title: "About", shortcut: "") {
                            onOpenAbout()
                        }
                        MaccyMenuRow(title: "Quit", shortcut: "⌘Q") {
                            store.handleQuit()
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .onAppear {
            searchFocused = true
            selectedIndex = 0
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onChange(of: store.searchQuery) { _, _ in
            selectedIndex = 0
        }
        .onChange(of: store.statusHint) { _, newVal in
            guard newVal != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                if store.statusHint == newVal { store.statusHint = nil }
            }
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

            // Shift+Cmd+V -> Copy & Paste OCR text of selected image!
            if flags == [.command, .shift], chars == "v" {
                if let item = selectedItem, item.kind == .image {
                    store.copyAndPasteOCRText(of: item, pasteAfter: true)
                    return nil
                }
            }
            // Cmd+, -> Preferences
            if flags == [.command], chars == "," {
                onOpenPreferences()
                return nil
            }
            // Option+P -> Pin/Unpin
            if flags == [.option], chars == "p" {
                if let item = selectedItem {
                    store.togglePin(item)
                    return nil
                }
            }
            // Option+Backspace -> Delete
            if flags == [.option], event.keyCode == 51 {
                if let item = selectedItem {
                    store.delete(item)
                    return nil
                }
            }
            // Control+Space -> Toggle Preview pane
            if flags == [.control], event.keyCode == 49 {
                store.showPreviewPane.toggle()
                return nil
            }
            // Arrow Up / Down
            if event.keyCode == 126 {
                if selectedIndex > 0 { selectedIndex -= 1 }
                return nil
            }
            if event.keyCode == 125 {
                if selectedIndex < visibleItems.count - 1 { selectedIndex += 1 }
                return nil
            }
            // Return -> copy selected
            if event.keyCode == 36 {
                if let item = selectedItem {
                    store.copyItem(item)
                    return nil
                }
            }
            // Cmd+1..9 -> copy item
            if flags == [.command], let num = Int(chars), (1...9).contains(num) {
                if num - 1 < visibleItems.count {
                    store.copyItem(visibleItems[num - 1])
                    return nil
                }
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func shortcutHint(for index: Int, item: ClipItem) -> String {
        if let pk = item.pinKey, !pk.isEmpty { return "⌘\(pk.uppercased())" }
        if item.isPinned { return "pin" }
        if index < 9 { return "⌘\(index + 1)" }
        return ""
    }
}

private struct MaccyRow: View {
    let item: ClipItem
    let imageURL: URL?
    let imageHeight: Double
    let showSpecialSymbols: Bool
    let shortcutLabel: String
    let isSelected: Bool
    let onCopyOCR: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            if item.kind == .image, let url = imageURL, let img = NSImage(contentsOf: url) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 68, maxHeight: imageHeight, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                if let ocr = item.ocrText, !ocr.isEmpty {
                    Text(ocr.replacingOccurrences(of: "\n", with: " "))
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                }
            } else {
                Text(compactLabel)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
            }

            Spacer(minLength: 6)

            // Visible non-shortcut fallback button on every image row when selected/hovered!
            if isSelected, let onCopyOCR {
                Button("OCR", action: onCopyOCR)
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.24)))
                    .help("Copy & paste OCR text (⇧⌘V)")
            }

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.95) : Color.accentColor)
            }
            if !shortcutLabel.isEmpty && shortcutLabel != "pin" {
                Text(shortcutLabel)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, item.kind == .image ? 4 : 5)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isSelected ? Color.accentColor : Color.clear)
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
    }

    private var compactLabel: String {
        if let custom = item.customTitle, !custom.isEmpty { return custom }
        switch item.kind {
        case .text:
            let base = (item.text ?? "").trimmingCharacters(in: .whitespaces)
            return showSpecialSymbols ? base.replacingOccurrences(of: "\n", with: "↵") : base.replacingOccurrences(of: "\n", with: " ")
        case .file:
            return item.filePaths.first.map { ($0 as NSString).lastPathComponent } ?? "File"
        case .image:
            return "Image"
        }
    }
}

private struct MaccyMenuRow: View {
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(hovered ? Color.white : Color.primary)
                Spacer()
                Text(shortcut)
                    .font(.caption)
                    .foregroundStyle(hovered ? Color.white.opacity(0.9) : Color.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(hovered ? Color.accentColor : Color.clear)
                    .padding(.horizontal, 4)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}
