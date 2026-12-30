import BeamClipCore
import SwiftUI

public struct BeamClipPreferencesView: View {
    @ObservedObject var store: ClipboardHistoryStore
    public init(store: ClipboardHistoryStore) { self.store = store }
    @State private var ignoreTab = 0
    @State private var newIgnoreApp = ""
    @State private var newIgnoreType = ""
    @State private var newIgnoreRegex = ""

    public var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
            storageTab
                .tabItem { Label("Storage", systemImage: "externaldrive") }
            appearanceTab
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
            pinsTab
                .tabItem { Label("Pins", systemImage: "pin") }
            ignoreTabView
                .tabItem { Label("Ignore", systemImage: "nosign") }
            advancedTab
                .tabItem { Label("Advanced", systemImage: "gearshape.2") }
        }
        .padding(16)
        .frame(width: 520, height: 470)
    }

    private var generalTab: some View {
        Form {
            Toggle("Launch at login", isOn: $store.settings.launchAtLogin)
            Toggle("Check for updates automatically", isOn: $store.settings.checkUpdatesAutomatically)
            Divider()
            LabeledContent("Open") {
                TextField("⇧⌘C", text: $store.settings.openHotkey).frame(width: 120)
            }
            LabeledContent("Pin") {
                TextField("⌥P", text: $store.settings.pinHotkey).frame(width: 120)
            }
            LabeledContent("Delete") {
                TextField("⌥⌫", text: $store.settings.deleteHotkey).frame(width: 120)
            }
            LabeledContent("Preview") {
                TextField("⌃Space", text: $store.settings.previewHotkey).frame(width: 120)
            }
            Divider()
            Picker("Search", selection: $store.settings.searchMode) {
                ForEach(ClipSearchMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            Divider()
            Toggle("Paste automatically", isOn: $store.settings.pasteAutomatically)
            Toggle("Paste without formatting", isOn: $store.settings.pasteWithoutFormatting)
            Toggle("Enable Vision OCR on images", isOn: $store.settings.ocrEnabled)
            Text("Use ⇧⌘V (or the OCR button on any image) to copy and paste text extracted from screenshots.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private var storageTab: some View {
        Form {
            Section("Save") {
                Toggle("Files", isOn: $store.settings.saveFiles)
                Toggle("Images", isOn: $store.settings.saveImages)
                Toggle("Text", isOn: $store.settings.saveText)
                Text("Change what types of copied content should be stored.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Stepper("Size: \(store.settings.maxHistorySize)", value: $store.settings.maxHistorySize, in: 20...1000, step: 20)
                    Spacer()
                    Text(store.storageBytesString)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Picker("Sort by", selection: $store.settings.sortBy) {
                    ForEach(ClipSortMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var appearanceTab: some View {
        Form {
            Picker("Popup at", selection: $store.settings.popupAt) {
                ForEach(ClipPopupPosition.allCases, id: \.self) { pos in
                    Text(pos.rawValue).tag(pos)
                }
            }
            Picker("Pin to", selection: $store.settings.pinTo) {
                ForEach(ClipPinPosition.allCases, id: \.self) { pos in
                    Text(pos.rawValue).tag(pos)
                }
            }
            Stepper("Image height: \(Int(store.settings.imageHeight))", value: $store.settings.imageHeight, in: 24...80, step: 4)
            Toggle("Open Preview pane by default", isOn: $store.settings.openPreviewAutomatically)
            Stepper("Preview delay: \(store.settings.previewDelayMs) ms", value: $store.settings.previewDelayMs, in: 200...4000, step: 100)
            Picker("Highlight matches", selection: $store.settings.highlightMatches) {
                ForEach(ClipHighlightStyle.allCases, id: \.self) { style in
                    Text(style.rawValue).tag(style)
                }
            }
            Divider()
            Toggle("Show special symbols", isOn: $store.settings.showSpecialSymbols)
            Toggle("Show menu icon", isOn: $store.settings.showMenuIcon)
            Toggle("Show recent copy next to menu icon", isOn: $store.settings.showRecentCopyNextToMenuIcon)
            Picker("Show search field", selection: $store.settings.showSearchField) {
                ForEach(ClipSearchVisibility.allCases, id: \.self) { v in
                    Text(v.rawValue).tag(v)
                }
            }
            Toggle("Show title before search field", isOn: $store.settings.showTitleBeforeSearchField)
            Toggle("Show application icons", isOn: $store.settings.showApplicationIcons)
            Toggle("Show hex color swatch", isOn: $store.settings.showHexColorSwatch)
            Toggle("Show footer", isOn: $store.settings.showFooter)
        }
        .formStyle(.grouped)
    }

    private var pinsTab: some View {
        let pinned = store.items.filter(\.isPinned)
        return VStack(alignment: .leading, spacing: 8) {
            if pinned.isEmpty {
                ContentUnavailableView(
                    "No Pinned Items",
                    systemImage: "pin",
                    description: Text("Pin items from the BeamClip menu (⌥P or right-click › Pin) to customize their hotkey, title, and content.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(pinned) { item in
                    HStack(spacing: 8) {
                        TextField("Key", text: Binding(
                            get: { item.pinKey ?? "" },
                            set: { store.updatePin(id: item.id, key: $0, title: item.customTitle, content: item.text) }
                        ))
                        .frame(width: 44)
                        .textFieldStyle(.roundedBorder)

                        TextField("Title", text: Binding(
                            get: { item.customTitle ?? item.displayTitle },
                            set: { store.updatePin(id: item.id, key: item.pinKey, title: $0, content: item.text) }
                        ))
                        .textFieldStyle(.roundedBorder)

                        Button {
                            store.togglePin(item)
                        } label: {
                            Image(systemName: "pin.slash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            Text("You can customize the hotkey, title, and content of any pinned item.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var ignoreTabView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $ignoreTab) {
                Text("Applications").tag(0)
                Text("Pasteboard types").tag(1)
                Text("Regular expressions").tag(2)
            }
            .pickerStyle(.segmented)

            if ignoreTab == 0 {
                List {
                    ForEach(store.settings.ignoredApps, id: \.self) { app in
                        HStack {
                            Text(app)
                            Spacer()
                            Button("Remove") { store.settings.ignoredApps.removeAll { $0 == app } }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                HStack {
                    TextField("Bundle ID (e.g. com.1password.1password)", text: $newIgnoreApp)
                    Button("Add") {
                        let t = newIgnoreApp.trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty && !store.settings.ignoredApps.contains(t) {
                            store.settings.ignoredApps.append(t)
                            newIgnoreApp = ""
                        }
                    }
                }
                Toggle("Ignore all applications except listed", isOn: $store.settings.ignoreAllExceptListed)
            } else if ignoreTab == 1 {
                List {
                    ForEach(store.settings.ignoredPasteboardTypes, id: \.self) { t in
                        HStack {
                            Text(t)
                            Spacer()
                            Button("Remove") { store.settings.ignoredPasteboardTypes.removeAll { $0 == t } }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                HStack {
                    TextField("Pasteboard UTI", text: $newIgnoreType)
                    Button("Add") {
                        let t = newIgnoreType.trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty && !store.settings.ignoredPasteboardTypes.contains(t) {
                            store.settings.ignoredPasteboardTypes.append(t)
                            newIgnoreType = ""
                        }
                    }
                }
            } else {
                List {
                    ForEach(store.settings.ignoredRegexes, id: \.self) { r in
                        HStack {
                            Text(r)
                            Spacer()
                            Button("Remove") { store.settings.ignoredRegexes.removeAll { $0 == r } }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                HStack {
                    TextField("Regular expression", text: $newIgnoreRegex)
                    Button("Add") {
                        let t = newIgnoreRegex.trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty && !store.settings.ignoredRegexes.contains(t) {
                            store.settings.ignoredRegexes.append(t)
                            newIgnoreRegex = ""
                        }
                    }
                }
            }
        }
    }

    private var advancedTab: some View {
        Form {
            Toggle("Turn off", isOn: $store.settings.turnOff)
            Text("Temporarily ignore all new copies.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            Toggle("Clear history on quit", isOn: $store.settings.clearHistoryOnQuit)
            Toggle("Clear the system clipboard too", isOn: $store.settings.clearSystemClipboardOnQuit)
        }
        .formStyle(.grouped)
    }
}

