#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/Sonora.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

echo "==> Building Sonora ($CONFIG)..."
cd "$ROOT_DIR"

SWIFT_EXTRA_FLAGS=()
XCODE_SWIFTUI_PLUGINS="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
PLUGIN_SERVER="/Library/Developer/CommandLineTools/usr/bin/swift-plugin-server"
if [[ -d "$XCODE_SWIFTUI_PLUGINS" && -x "$PLUGIN_SERVER" ]]; then
    SWIFT_EXTRA_FLAGS+=(-Xswiftc -external-plugin-path -Xswiftc "$XCODE_SWIFTUI_PLUGINS#$PLUGIN_SERVER")
fi

swift build -c "$CONFIG" --product SonoraApp "${SWIFT_EXTRA_FLAGS[@]}"

BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path "${SWIFT_EXTRA_FLAGS[@]}")/SonoraApp"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: Binary not found at $BIN_PATH"
    exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/Sonora"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS/Info.plist"

if [[ -d "$ROOT_DIR/Resources/SamplePlugins" ]]; then
    mkdir -p "$RESOURCES_DIR/SamplePlugins"
    cp -R "$ROOT_DIR/Resources/SamplePlugins/"* "$RESOURCES_DIR/SamplePlugins/" 2>/dev/null || true
fi

# Generate AppIcon.icns dynamically if not already present
ICON_ICNS="$ROOT_DIR/Resources/AppIcon.icns"
if [[ ! -f "$ICON_ICNS" ]] && command -v iconutil >/dev/null 2>&1; then
    echo "==> Generating Sonora AppIcon.icns..."
    ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
    rm -rf "$ICONSET_DIR"
    mkdir -p "$ICONSET_DIR"

    swift - "$ICONSET_DIR" <<'SWIFT_ICON'
import AppKit

let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = s * 0.08
    let iconRect = rect.insetBy(dx: inset, dy: inset)
    let radius = iconRect.width * 0.225
    let path = NSBezierPath(roundedRect: iconRect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.99, green: 0.34, blue: 0.43, alpha: 1.0),
        NSColor(calibratedRed: 0.98, green: 0.14, blue: 0.24, alpha: 1.0),
        NSColor(calibratedRed: 0.80, green: 0.06, blue: 0.19, alpha: 1.0)
    ])!
    gradient.draw(in: path, angle: -55)

    // Subtle inner top sheen
    NSColor.white.withAlphaComponent(0.18).setStroke()
    path.lineWidth = max(1.0, s * 0.015)
    path.stroke()

    // Draw clean musical eighth-note beam icon in white
    NSColor.white.setFill()
    let centerX = s * 0.5
    let centerY = s * 0.5
    let headW = s * 0.155
    let headH = s * 0.115

    let leftHead = NSBezierPath(ovalIn: NSRect(x: centerX - s * 0.21, y: centerY - s * 0.24, width: headW, height: headH))
    let rightHead = NSBezierPath(ovalIn: NSRect(x: centerX + s * 0.05, y: centerY - s * 0.19, width: headW, height: headH))
    leftHead.fill()
    rightHead.fill()

    let stemW = max(2.0, s * 0.058)
    NSBezierPath(rect: NSRect(x: centerX - s * 0.21 + headW - stemW, y: centerY - s * 0.19, width: stemW, height: s * 0.37)).fill()
    NSBezierPath(rect: NSRect(x: centerX + s * 0.05 + headW - stemW, y: centerY - s * 0.14, width: stemW, height: s * 0.37)).fill()

    let beam = NSBezierPath()
    let x1 = centerX - s * 0.21 + headW - stemW
    let x2 = centerX + s * 0.05 + headW
    let y1 = centerY + s * 0.18
    let y2 = centerY + s * 0.23
    let beamH = max(3.0, s * 0.085)
    beam.move(to: NSPoint(x: x1, y: y1))
    beam.line(to: NSPoint(x: x2, y: y2))
    beam.line(to: NSPoint(x: x2, y: y2 - beamH))
    beam.line(to: NSPoint(x: x1, y: y1 - beamH))
    beam.close()
    beam.fill()

    NSGraphicsContext.restoreGraphicsState()
    let pngData = rep.representation(using: .png, properties: [:])!
    try! pngData.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(filename))
}
SWIFT_ICON

    iconutil -c icns "$ICONSET_DIR" -o "$ICON_ICNS" || true
    rm -rf "$ICONSET_DIR"
fi

if [[ -f "$ICON_ICNS" ]]; then
    cp "$ICON_ICNS" "$RESOURCES_DIR/AppIcon.icns"
fi

# Ad-hoc sign so macOS allows execution & local entitlements cleanly
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "==> Bundled successfully: $APP_BUNDLE"
