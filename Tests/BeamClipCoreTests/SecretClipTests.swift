import AppKit
import XCTest
@testable import BeamClipCore

/// Uses a private pasteboard, a temporary folder and made-up clips. Never touches the real clipboard or history.
@MainActor
final class SecretClipTests: XCTestCase {
    private var pb: NSPasteboard!
    private var dir: URL!
    private var front: String?

    override func setUp() async throws {
        pb = NSPasteboard.withUniqueName()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("BeamClipTests-\(UUID().uuidString)")
        front = "com.example.editor"
    }

    override func tearDown() async throws {
        pb.releaseGlobally()
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeStore(monitor: Bool = false) -> ClipboardHistoryStore {
        let store = ClipboardHistoryStore(
            storageDir: dir, monitorPasteboard: monitor, pasteboard: pb,
            frontmostApp: { [unowned self] in .init(bundleId: self.front, name: "Test") }
        )
        store.stopMonitoring()
        store.settings.ocrEnabled = false
        return store
    }

    private func copy(_ text: String, marker: String? = nil) {
        pb.clearContents()
        pb.setString(text, forType: .string)
        if let marker { pb.setString("", forType: .init(marker)) }
    }

    private func png() -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        return rep.representation(using: .png, properties: [:])!
    }

    private let passwordApps = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.apple.keychainaccess", "com.apple.Passwords"
    ]

    func testOrdinaryClipsAreStillRecorded() {
        let store = makeStore()
        copy("hello"); store.checkPasteboard()
        pb.clearContents(); pb.setData(png(), forType: .png); store.checkPasteboard()
        XCTAssertEqual(store.items.map(\.kind), [.image, .text])
    }

    func testMarkedClipsAreNeverRecorded() {
        let store = makeStore()
        for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"] {
            copy("fake-secret", marker: marker); store.checkPasteboard()
        }
        XCTAssertTrue(store.items.isEmpty)
    }

    func testMarkerOnALaterItemCounts() {
        let store = makeStore()
        let plain = NSPasteboardItem(), secret = NSPasteboardItem()
        plain.setString("fake-secret", forType: .string)
        secret.setString("x", forType: .init("org.nspasteboard.ConcealedType"))
        pb.clearContents(); pb.writeObjects([plain, secret]); store.checkPasteboard()
        XCTAssertTrue(store.items.isEmpty)
    }

    func testPasswordAppsAreNeverRecorded() {
        let store = makeStore()
        for app in passwordApps {
            front = app
            copy("fake-secret"); store.checkPasteboard()
            XCTAssertTrue(store.items.isEmpty, app)
        }
    }

    func testSwitchingAwayBeforeTheNextCheckIsStillIgnored() {
        let store = makeStore()
        front = "com.bitwarden.desktop"; store.checkPasteboard()
        copy("fake-secret"); front = "com.example.editor"; store.checkPasteboard()
        XCTAssertTrue(store.items.isEmpty)
        store.checkPasteboard(); copy("hello"); store.checkPasteboard()
        XCTAssertEqual(store.items.map(\.text), ["hello"])
    }

    func testAllowListCannotBypassIt() {
        let store = makeStore()
        store.settings.ignoreAllExceptListed = true
        store.settings.ignoredApps = ["com.example.editor", "com.bitwarden.desktop"]
        front = "com.bitwarden.desktop"; copy("fake-secret"); store.checkPasteboard()
        front = "com.example.editor"; store.checkPasteboard()
        copy("fake-secret", marker: "org.nspasteboard.ConcealedType"); store.checkPasteboard()
        XCTAssertTrue(store.items.isEmpty)
        copy("allowed"); store.checkPasteboard()
        front = "com.example.other"; copy("not listed"); store.checkPasteboard()
        front = nil; copy("unknown app"); store.checkPasteboard()
        XCTAssertEqual(store.items.map(\.text), ["allowed"])
    }

    func testImageArrivingLateOnAnIgnoredClipIsIgnored() {
        let store = makeStore()
        front = "com.bitwarden.desktop"
        pb.clearContents(); pb.setString("fake-secret", forType: .string); store.checkPasteboard()
        front = "com.example.editor"; store.checkPasteboard(); store.checkPasteboard()
        pb.addTypes([.png], owner: nil); pb.setData(png(), forType: .png); store.checkPasteboard()
        XCTAssertTrue(store.items.isEmpty)
    }

    func testMarkerArrivingAfterAnEmptyClipIsIgnored() {
        let store = makeStore()
        pb.clearContents(); store.checkPasteboard()  // Chromium empties the clipboard first
        pb.addTypes([.string, .init("org.nspasteboard.ConcealedType")], owner: nil)
        pb.setString("fake-secret", forType: .string); store.checkPasteboard()
        XCTAssertTrue(store.items.isEmpty)
    }

    func testStartupImageCaptureObeysTheRules() {
        pb.clearContents(); pb.setData(png(), forType: .png)
        XCTAssertEqual(makeStore(monitor: true).items.count, 1)
        try? FileManager.default.removeItem(at: dir)
        front = "com.1password.1password"
        XCTAssertTrue(makeStore(monitor: true).items.isEmpty)
        front = "com.example.editor"
        pb.addTypes([.init("org.nspasteboard.ConcealedType")], owner: nil)
        XCTAssertTrue(makeStore(monitor: true).items.isEmpty)
    }

    func testOldSavedSettingsAreCovered() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(BeamClipSettings()).write(to: dir.appendingPathComponent("settings.json"))
        let store = makeStore()
        XCTAssertTrue(store.settings.ignoredApps.isEmpty)
        front = "com.apple.keychainaccess"; copy("fake-secret"); store.checkPasteboard()
        XCTAssertTrue(store.items.isEmpty)
    }
}
