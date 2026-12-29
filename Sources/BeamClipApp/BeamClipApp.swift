import AppKit
import BeamClipCore
import SwiftUI

@main
struct BeamClipApp: App {
    @StateObject private var store = ClipboardHistoryStore()

    var body: some Scene {
        MenuBarExtra("BeamClip", systemImage: "paperclip") {
            BeamClipPopoverView(store: store)
                .frame(width: 360, height: 460)
        }
        .menuBarExtraStyle(.window)
    }
}

struct BeamClipPopoverView: View {
    @ObservedObject var store: ClipboardHistoryStore

    var body: some View {
        VStack(spacing: 0) {
            // Search bar (searches text, filenames, source app, AND OCR text inside images!)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search clipboard & image text (OCR)...", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                if !store.searchQuery.isEmpty {
                    Button {
                        store.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(10)

            Divider()

            if store.filteredItems.isEmpty {
                ContentUnavailableView(
                    store.searchQuery.isEmpty ? "Clipboard Empty" : "No Matches",
                    systemImage: store.searchQuery.isEmpty ? "doc.on.clipboard" : "magnifyingglass",
                    description: Text(store.searchQuery.isEmpty ? "Copy text, files, or screenshots to build your searchable history." : "Nothing matched “\(store.searchQuery)”.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(store.filteredItems) { item in
                    HStack(spacing: 10) {
                        if item.kind == .image, let url = store.imageURL(for: item), let img = NSImage(contentsOf: url) {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        } else {
                            Image(systemName: item.kind == .file ? "doc.fill" : "text.alignleft")
                                .frame(width: 24)
                                .foregroundStyle(item.isPinned ? Color.accentColor : Color.secondary)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.displayTitle)
                                .font(.callout)
                                .lineLimit(2)
                            HStack(spacing: 6) {
                                if item.isPinned {
                                    Label("Pinned", systemImage: "pin.fill")
                                        .font(.caption2)
                                        .foregroundStyle(Color.accentColor)
                                }
                                if let app = item.sourceApp {
                                    Text(app)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Spacer()

                        if item.kind == .image, let ocr = item.ocrText, !ocr.isEmpty {
                            Button("OCR") {
                                store.copyOCRText(of: item)
                            }
                            .controlSize(.mini)
                            .help("Copy text extracted from this image")
                        }

                        Button {
                            store.togglePin(item)
                        } label: {
                            Image(systemName: item.isPinned ? "pin.slash" : "pin")
                        }
                        .buttonStyle(.borderless)
                        .help(item.isPinned ? "Unpin" : "Pin")

                        Button {
                            store.delete(item)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Delete")
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        store.copyItem(item)
                    }
                }
            }

            Divider()

            HStack {
                Toggle("OCR", isOn: $store.ocrEnabled)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                Button("Clear Unpinned") {
                    store.clearUnpinned()
                }
                .font(.caption)
                .buttonStyle(.borderless)
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .font(.caption)
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}
