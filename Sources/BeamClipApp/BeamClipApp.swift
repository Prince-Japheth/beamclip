import AppKit
import BeamClipCore
import BeamClipUI
import Combine
import SwiftUI


@main
enum BeamClipMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = BeamClipAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

private final class FloatingClipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class BeamClipAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let store = ClipboardHistoryStore()
    private var statusItem: NSStatusItem!
    private var panel: FloatingClipPanel!
    private var hostingView: NSHostingView<AnyView>!
    private var preferencesWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var openToken = UUID()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()
        configureStatusItem()
        configurePanel()
        bindStore()
    }

    /// Standard AppKit Edit menu so ⌘A, ⌘C, ⌘V, ⌘X, ⌘Z, and ⇧⌘Z work in the search bar & Preferences text fields.
    private func installMainMenu() {
        let mainMenu = NSMenu()
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusItemAppearance()
    }

    private func configurePanel() {
        panel = FloatingClipPanel(
            contentRect: NSRect(x: 0, y: 0, width: 356, height: 500),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.delegate = self

        hostingView = NSHostingView(rootView: AnyView(EmptyView()))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.masksToBounds = false
        panel.contentView = hostingView
        rebuildRootView()
    }

    private func rebuildRootView() {
        let width: CGFloat = store.showPreviewPane ? 660 : 420
        let root = BeamClipPopoverView(
            store: store,
            openToken: openToken,
            onOpenPreferences: { [weak self] in self?.openPreferences() },
            onOpenAbout: { [weak self] in self?.openAbout() },
            onClosePanel: { [weak self] in self?.closePanel() }
        )
        .frame(width: width, height: 490)
        .padding(EdgeInsets(top: 5, leading: 6, bottom: 8, trailing: 6))
        hostingView.rootView = AnyView(root)
    }

    private func bindStore() {
        store.$menuBarRecentTitle
            .combineLatest(store.$settings)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.updateStatusItemAppearance()
            }
            .store(in: &cancellables)

        store.$showPreviewPane
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.rebuildRootView()
                if self.panel.isVisible {
                    self.positionPanel(anchorToStatusButton: false)
                }
            }
            .store(in: &cancellables)
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }
        if store.settings.showMenuIcon {
            let img = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "BeamClip")
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
        } else {
            button.image = nil
            button.imagePosition = .noImage
        }
        if let recent = store.menuBarRecentTitle, !recent.isEmpty {
            button.title = " \(recent)"
        } else {
            button.title = ""
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if panel.isVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    private func openPanel() {
        openToken = UUID()
        store.showPreviewPane = store.settings.openPreviewAutomatically
        rebuildRootView()
        positionPanel(anchorToStatusButton: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        statusItem.button?.highlight(true)
        installMonitors()
    }

    private func closePanel() {
        removeMonitors()
        if panel.isVisible {
            panel.orderOut(nil)
        }
        statusItem.button?.highlight(false)
    }

    private func positionPanel(anchorToStatusButton: Bool) {
        hostingView.layoutSubtreeIfNeeded()
        let fitted = hostingView.fittingSize
        let targetWidth = max(420, ceil(fitted.width))
        let targetHeight = max(200, ceil(fitted.height))
        let targetSize = NSSize(width: targetWidth, height: targetHeight)

        let buttonScreenRect: NSRect? = statusItem.button.flatMap { button in
            guard let btnWindow = button.window else { return nil }
            return btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
        }
        let screenFrame: NSRect = {
            if let btnRect = buttonScreenRect,
               let screen = NSScreen.screens.first(where: { $0.frame.intersects(btnRect) }) {
                return screen.frame
            }
            return NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        }()

        var originX: CGFloat
        var topY: CGFloat
        if anchorToStatusButton, let btnRect = buttonScreenRect {
            originX = btnRect.minX - 6
            topY = btnRect.minY
        } else {
            originX = panel.frame.origin.x
            topY = panel.frame.maxY
        }

        let maxOriginX = screenFrame.maxX - targetSize.width - 4
        let minOriginX = screenFrame.minX + 4
        if maxOriginX >= minOriginX {
            originX = min(max(originX, minOriginX), maxOriginX)
        } else {
            originX = screenFrame.minX
        }
        let originY = topY - targetSize.height
        let newFrame = NSRect(origin: NSPoint(x: originX, y: originY), size: targetSize)
        hostingView.frame = NSRect(origin: .zero, size: targetSize)
        panel.setFrame(newFrame, display: true, animate: false)
    }

    private func installMonitors() {
        removeMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel.isVisible else { return }
                let mouseLoc = NSEvent.mouseLocation
                if self.panel.frame.contains(mouseLoc) { return }
                if let button = self.statusItem.button, let btnWindow = button.window {
                    let btnRect = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
                    if btnRect.contains(mouseLoc) { return }
                }
                self.closePanel()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, let self, self.panel.isVisible {
                self.closePanel()
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func centerWindow(_ window: NSWindow) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            window.center()
            return
        }
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(
            x: visible.origin.x + floor((visible.width - size.width) / 2),
            y: visible.origin.y + floor((visible.height - size.height) / 2)
        ))
    }

    private func openPreferences() {
        closePanel()
        if preferencesWindow == nil {
            let hosting = NSHostingController(rootView: BeamClipPreferencesView(store: store))
            let win = NSWindow(contentViewController: hosting)
            win.title = "BeamClip Preferences"
            win.styleMask = [.titled, .closable, .miniaturizable]
            win.setContentSize(NSSize(width: 520, height: 470))
            win.isReleasedWhenClosed = false
            win.delegate = self
            preferencesWindow = win
        }
        if let win = preferencesWindow {
            win.setContentSize(NSSize(width: 520, height: 470))
            win.layoutIfNeeded()
            centerWindow(win)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async { [weak self, weak win] in
                guard let self, let win else { return }
                self.centerWindow(win)
            }
        }
    }

    private func openAbout() {
        closePanel()
        if aboutWindow == nil {
            let hosting = NSHostingController(rootView: BeamClipAboutView())
            hosting.safeAreaRegions = []
            let win = NSWindow(contentViewController: hosting)
            win.title = "About BeamClip"
            win.styleMask = [.titled, .closable, .fullSizeContentView]
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = true
            win.isOpaque = false
            win.backgroundColor = .clear
            win.setContentSize(NSSize(width: 290, height: 275))
            win.isReleasedWhenClosed = false
            win.delegate = self
            aboutWindow = win
        }
        if let win = aboutWindow {
            win.setContentSize(NSSize(width: 290, height: 275))
            win.layoutIfNeeded()
            centerWindow(win)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if preferencesWindow?.isVisible != true && aboutWindow?.isVisible != true {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

