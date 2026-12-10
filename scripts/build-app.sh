#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="LeanLawBar"
BUNDLE_ID="com.intothederk.leanlawbar"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"

echo "Building $APP_NAME (release)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BINARY_PATH="$BIN_DIR/$APP_NAME"
if [[ ! -x "$BINARY_PATH" ]]; then
  echo "Error: built binary not found at $BINARY_PATH" >&2
  exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BINARY_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

# Generate vector Gavel AppIcon.icns into Resources/
ICONSET_DIR="$DIST_DIR/$APP_NAME.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func renderIcon(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }

    let s = CGFloat(pixelSize)
    let scale = s / 1024.0
    let scaleTx = NSAffineTransform()
    scaleTx.scale(by: scale)
    scaleTx.concat()

    // Rounded judicial navy background
    let bgRect = NSRect(x: 64, y: 64, width: 896, height: 896)
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 200, yRadius: 200)
    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.08, green: 0.14, blue: 0.25, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.14, green: 0.25, blue: 0.42, alpha: 1.0)
    )
    gradient?.draw(in: bgPath, angle: 90)

    NSColor(calibratedRed: 0.88, green: 0.72, blue: 0.36, alpha: 0.45).setStroke()
    bgPath.lineWidth = 10
    bgPath.stroke()

    // Sounding block
    NSColor(calibratedRed: 0.94, green: 0.80, blue: 0.48, alpha: 1.0).setFill()
    NSBezierPath(roundedRect: NSRect(x: 200, y: 210, width: 380, height: 74), xRadius: 30, yRadius: 30).fill()

    // Warm ivory / brass gavel
    let gTx = NSAffineTransform()
    gTx.translateX(by: 470, yBy: 620)
    gTx.rotate(byDegrees: 42)
    gTx.concat()

    NSColor(calibratedRed: 0.98, green: 0.95, blue: 0.88, alpha: 1.0).setFill()
    NSBezierPath(roundedRect: NSRect(x: -135, y: -78, width: 270, height: 156), xRadius: 22, yRadius: 22).fill()

    NSColor(calibratedRed: 0.94, green: 0.78, blue: 0.42, alpha: 1.0).setFill()
    NSBezierPath(roundedRect: NSRect(x: -195, y: -112, width: 70, height: 224), xRadius: 28, yRadius: 28).fill()
    NSBezierPath(roundedRect: NSRect(x: 125, y: -112, width: 70, height: 224), xRadius: 28, yRadius: 28).fill()
    NSBezierPath(roundedRect: NSRect(x: -44, y: -490, width: 88, height: 420), xRadius: 42, yRadius: 42).fill()

    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    if let data = renderIcon(pixelSize: px) {
        try data.write(to: outDir.appendingPathComponent(name))
    }
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>$APP_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_DIR"
echo "Built and signed: $APP_DIR"
