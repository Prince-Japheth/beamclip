import AppKit
import BeamClipCore
import SwiftUI

@main
struct BeamClipApp: App {
    @StateObject private var store = ClipboardHistoryStore()

    var body: some Scene {
        MenuBarExtra("BeamClip", systemImage: "paperclip") {
            BeamClipPopoverView(store: store)
                .frame(width: store.showPreviewPane ? 560 : 340, height: 480)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Maccy-inspired compact clipboard popover with blue selection highlight, right-aligned
/// keyboard shortcuts (⌘1–⌘9), image thumbnails, Shift+Cmd+V OCR paste, and optional preview pane.
struct BeamClipPopoverView: View {
    @ObservedObject var store: ClipboardHistoryStore
    @State private var selectedIndex: Int = 0
    @State private var hoveredID: UUID?
    @FocusState private var searchFocused: Bool

    private var visibleItems: [ClipItem] {
        store.filteredItems
    }

    private var selectedItem: ClipItem? {
        guard selectedIndex >= 0 && selectedIndex < visibleItems.count else { return visibleItems.first }
        return visibleItems[selectedIndex]
    }

    var body: some View {
        VStack(spacing: 0) {
            // Compact Maccy-style search header
            HStack(spacing: 8) {
                Text("BeamClip")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)

                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextField("type to search...", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($searchFocused)
                    .onSubmit {
                        if let item = selectedItem {
                            store.copyItem(item)
                        }
                    }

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
                .help("Toggle preview")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider()

            HStack(spacing: 0) {
                // History list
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
                                MaccyRow(
                                    item: item,
                                    imageURL: store.imageURL(for: item),
                                    shortcutLabel: shortcutHint(for: index, item: item),
                                    isSelected: isSelected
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
                                    if item.kind == .image {
                                        Button("Paste OCR Text (⇧⌘V)") {
                                            store.copyAndPasteOCRText(of: item)
                                        }
                                    }
                                    Button(item.isPinned ? "Unpin" : "Pin") {
                                        store.togglePin(item)
                                    }
                                    Divider()
                                    Button("Delete", role: .destructive) {
                                        store.delete(item)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // Optional right preview pane
                if store.showPreviewPane, let item = selectedItem {
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        if item.kind == .image, let url = store.imageURL(for: item), let img = NSImage(contentsOf: url) {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: 200)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            if let ocr = item.ocrText, !ocr.isEmpty {
                                Text("OCR TEXT")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ScrollView {
                                    Text(ocr)
                                        .font(.caption)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                Button("Paste OCR Text (⇧⌘V)") {
                                    store.copyAndPasteOCRText(of: item)
                                }
                                .controlSize(.small)
                            } else {
                                Text("No OCR text detected yet.")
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
                    .frame(width: 220)
                }
            }

            Divider()

            // Hidden keyboard shortcut buttons for Maccy-like navigation + Shift+Cmd+V OCR paste
            ZStack {
                Button("") {
                    if let item = selectedItem, item.kind == .image {
                        store.copyAndPasteOCRText(of: item)
                    } else if let item = selectedItem {
                        store.copyItem(item)
                    }
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])

                Button("") {
                    if selectedIndex > 0 { selectedIndex -= 1 }
                }
                .keyboardShortcut(.upArrow, modifiers: [])

                Button("") {
                    if selectedIndex < visibleItems.count - 1 { selectedIndex += 1 }
                }
                .keyboardShortcut(.downArrow, modifiers: [])

                Button("") { store.clearUnpinned() }
                    .keyboardShortcut(.delete, modifiers: [.command, .option])

                ForEach(1..<10, id: \.self) { num in
                    Button("") {
                        if num - 1 < visibleItems.count {
                            store.copyItem(visibleItems[num - 1])
                        }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(num)")), modifiers: .command)
                }
            }
            .frame(width: 0, height: 0)
            .opacity(0)

            // Compact Maccy-style bottom menu
            VStack(spacing: 1) {
                MaccyMenuRow(title: "Clear all", shortcut: "⌥⌘⌫") {
                    store.clearUnpinned()
                }
                MaccyMenuRow(title: store.ocrEnabled ? "OCR: On (click to turn off)" : "OCR: Off (click to turn on)", shortcut: "⇧⌘V") {
                    store.ocrEnabled.toggle()
                }
                MaccyMenuRow(title: "Quit", shortcut: "⌘Q") {
                    NSApp.terminate(nil)
                }
            }
            .padding(.vertical, 4)
        }
        .onAppear {
            searchFocused = true
            selectedIndex = 0
        }
        .onChange(of: store.searchQuery) { _, _ in
            selectedIndex = 0
        }
    }

    private func shortcutHint(for index: Int, item: ClipItem) -> String {
        if item.isPinned { return "pin" }
        if index < 9 { return "⌘\(index + 1)" }
        return ""
    }
}

private struct MaccyRow: View {
    let item: ClipItem
    let imageURL: URL?
    let shortcutLabel: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            if item.kind == .image, let url = imageURL, let img = NSImage(contentsOf: url) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 64, maxHeight: 38, alignment: .leading)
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

            Spacer(minLength: 8)

            if shortcutLabel == "pin" {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
            } else if !shortcutLabel.isEmpty {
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
        switch item.kind {
        case .text:
            return (item.text ?? "").replacingOccurrences(of: "\n", with: "↵").trimmingCharacters(in: .whitespaces)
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
