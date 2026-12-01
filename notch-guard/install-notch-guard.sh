#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DEST_DIR="$HOME/.codeisland"
PLIST_PATH="$HOME/Library/LaunchAgents/com.codeisland.agy-silent-watch.plist"

mkdir -p "$DEST_DIR" "$HOME/Library/LaunchAgents"
cp "$SCRIPT_DIR/agy-watch.py" "$DEST_DIR/agy-watch.py"
cp "$SCRIPT_DIR/agy-hook-wrapper.py" "$DEST_DIR/agy-hook-wrapper.py"
chmod +x "$DEST_DIR/agy-watch.py" "$DEST_DIR/agy-hook-wrapper.py"

# Ensure CodeIsland runs 100% silently and only expands on real permission/question prompts
defaults write com.codeisland.app soundEnabled -bool false 2>/dev/null || true
defaults write com.codeisland.app soundApprovalNeeded -bool false 2>/dev/null || true
defaults write com.codeisland.app soundTaskComplete -bool false 2>/dev/null || true
defaults write com.codeisland.app autoExpandOnCompletion -bool false 2>/dev/null || true
defaults write com.codeisland.app autoExpandOnPermission -bool true 2>/dev/null || true
defaults write com.codeisland.app autoExpandOnQuestion -bool true 2>/dev/null || true

cat > "$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.codeisland.agy-silent-watch</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/python3</string>
        <string>$DEST_DIR/agy-watch.py</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
</dict>
</plist>
PLIST

launchctl unload "$PLIST_PATH" 2>/dev/null || true
launchctl load "$PLIST_PATH"
echo "✅ Installed & started silent Notch Allow Guard ($PLIST_PATH)"
