import AppKit
import ImageIO
import SwiftUI

/// Downsampled image cache. Decoding always happens off the main thread so
/// scrolling past large screenshots never blocks the UI.
@MainActor
enum BeamClipImageCache {
    private struct Decoded: @unchecked Sendable { let image: CGImage? }

    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 200
        return c
    }()

    private static func key(_ url: URL, _ maxPixelSize: CGFloat) -> NSString {
        "\(url.path)|\(Int(maxPixelSize))" as NSString
    }

    static func cached(_ url: URL, maxPixelSize: CGFloat) -> NSImage? {
        cache.object(forKey: key(url, maxPixelSize))
    }

    static func load(_ url: URL, maxPixelSize: CGFloat) async -> NSImage? {
        if let hit = cached(url, maxPixelSize: maxPixelSize) { return hit }
        let decoded = await Task.detached(priority: .userInitiated) {
            Decoded(image: decode(url, maxPixelSize: maxPixelSize))
        }.value
        guard let cg = decoded.image else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(image, forKey: key(url, maxPixelSize))
        return image
    }

    nonisolated private static func decode(_ url: URL, maxPixelSize: CGFloat) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// Shows a stored clipboard image, loading it in the background.
public struct ClipThumbnail: View {
    let url: URL
    let maxPixelSize: CGFloat
    let cornerRadius: CGFloat
    @State private var loaded: (url: URL, image: NSImage?)?

    public init(url: URL, maxPixelSize: CGFloat, cornerRadius: CGFloat) {
        self.url = url
        self.maxPixelSize = maxPixelSize
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let current = loaded?.url == url ? loaded : nil
        ZStack {
            if let image = current?.image ?? BeamClipImageCache.cached(url, maxPixelSize: maxPixelSize) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else if current != nil {
                Image(systemName: "photo").foregroundStyle(.secondary)
            } else {
                Color.clear
            }
        }
        .task(id: url) {
            let image = await BeamClipImageCache.load(url, maxPixelSize: maxPixelSize)
            if !Task.isCancelled { loaded = (url, image) }
        }
    }
}

extension String {
    /// Bounded copy for display. Laying out or scanning a megabyte-sized clip
    /// on the main thread freezes the app; the full text is still what's copied.
    public func clippedForDisplay(_ limit: Int) -> String {
        guard let end = index(startIndex, offsetBy: limit, limitedBy: endIndex), end != endIndex else { return self }
        return self[..<end] + "…"
    }
}
