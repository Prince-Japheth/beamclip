#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT_DIR/dist/BeamClip.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

echo "Building BeamClip (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$ROOT_DIR/.build/release/BeamClip"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: built binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/BeamClip"
chmod +x "$MACOS_DIR/BeamClip"

# Stamp macOS 27.3 SDK version for native Liquid Glass rendering
if command -v vtool >/dev/null 2>&1; then
  vtool -set-build-version macos 14.0 27.3 -replace -output "$MACOS_DIR/BeamClip" "$MACOS_DIR/BeamClip" 2>/dev/null || true
fi

# Generate clean macOS app icon (.icns) programmatically
ICONSET_DIR="$(mktemp -d)/BeamClip.iconset"
mkdir -p "$ICONSET_DIR"
swift -e '
import AppKit
let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")
]
for (px, name) in sizes {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: px, height: px)
    let inset = CGFloat(px) * 0.08
    let card = rect.insetBy(dx: inset, dy: inset)
    let path = NSBezierPath(roundedRect: card, xRadius: card.width * 0.22, yRadius: card.height * 0.22)
    NSColor(calibratedRed: 0.13, green: 0.15, blue: 0.19, alpha: 1.0).setFill()
    path.fill()
    NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
    path.lineWidth = max(1, CGFloat(px) * 0.015)
    path.stroke()
    if let sym = NSImage(systemSymbolName: "paperclip", accessibilityDescription: nil) {
        let cfg = NSImage.SymbolConfiguration(pointSize: CGFloat(px) * 0.44, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        if let styled = sym.withSymbolConfiguration(cfg) {
            let sz = styled.size
            let drawRect = NSRect(x: (CGFloat(px) - sz.width) / 2, y: (CGFloat(px) - sz.height) / 2, width: sz.width, height: sz.height)
            styled.draw(in: drawRect)
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    if let data = rep.representation(using: .png, properties: [:]) {
        try data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
    }
}
' "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns"
rm -rf "$(dirname "$ICONSET_DIR")"

cat > "$CONTENTS/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>BeamClip</string>
    <key>CFBundleExecutable</key>
    <string>BeamClip</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.beamlink.beamclip</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>BeamClip</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep "BeamLink Local Dev" | head -n 1 | awk '{print $2}' || true)"
if [[ -n "$SIGN_ID" ]]; then
  echo "Signing $APP_DIR with BeamLink Local Dev ($SIGN_ID)..."
  codesign --force --sign "$SIGN_ID" "$APP_DIR"
else
  echo "Signing $APP_DIR ad-hoc..."
  codesign --force --sign - "$APP_DIR"
fi

echo "Done: $APP_DIR"

