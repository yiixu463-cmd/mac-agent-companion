#!/bin/zsh
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/MacAgentCompanion.app"
MACOS="$APP/Contents/MacOS"
RES="$APP/Contents/Resources"

mkdir -p "$MACOS" "$RES" "$DIR/wardrobe" /tmp/swift-module-cache

if [[ "${SKIP_SAMPLE_FETCH:-0}" != "1" ]]; then
    python3 "$DIR/fetch_sample_vrm.py" || true
fi

rm -rf "$RES/web"
ditto "$DIR/Resources/web" "$RES/web"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDisplayName</key>
    <string>MacAgentCompanion</string>
    <key>CFBundleExecutable</key>
    <string>MacAgentCompanion</string>
    <key>CFBundleIdentifier</key>
    <string>com.opensource.mac-agent-companion</string>
    <key>CFBundleName</key>
    <string>MacAgentCompanion</string>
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
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

swiftc \
    -swift-version 5 \
    -O \
    -module-cache-path /tmp/swift-module-cache \
    -framework AppKit \
    -framework Foundation \
    -framework WebKit \
    "$DIR/Sources/main.swift" \
    -o "$MACOS/MacAgentCompanion"

chmod +x "$MACOS/MacAgentCompanion"
codesign --force --deep --sign - "$APP" 2>/dev/null || true
echo "✅ Build complete: $APP"
echo "👉 Run: open \"$APP\""
