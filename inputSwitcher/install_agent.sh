#!/bin/bash
#
# install_agent.sh — install the background hotkey agent.
#
#   ./install_agent.sh                        install with Ctrl+Opt+Cmd+L
#   ./install_agent.sh --key k --mods ctrl,shift
#   ./install_agent.sh --uninstall
#
# The agent owns the hotkey itself and converts the selection by copying,
# converting and pasting, so it works in every app — unlike the Services
# route, which each app may or may not honour.  It needs Accessibility
# permission, granted once on first run.
#
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/src"
APP_DIR="$HOME/Applications/LayoutSwitcher.app"
PLIST="$HOME/Library/LaunchAgents/com.local.layoutswitcher.plist"
LOG="$HOME/Library/Logs/layout-switcher.log"
LABEL="com.local.layoutswitcher"

KEY="l"
MODS="ctrl,opt,cmd"
# Friendly names for non-letter keys, translated to virtual key codes here so
# the app itself never needs rebuilding to change the hotkey.
key_code() {
    case "$1" in
        space)  echo 49 ;;
        return|enter) echo 36 ;;
        tab)    echo 48 ;;
        esc|escape)   echo 53 ;;
        *)      echo "$1" ;;
    esac
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --key)  KEY="$(key_code "$2")";  shift 2 ;;
        --mods) MODS="$2"; shift 2 ;;
        --uninstall)
            launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
            rm -f "$PLIST"
            rm -rf "$APP_DIR"
            echo "Removed the agent, its login item and $APP_DIR."
            echo "Its entry under Privacy & Security > Accessibility can be deleted by hand."
            exit 0 ;;
        *) echo "unknown option: $1" >&2; exit 1 ;;
    esac
done

# Rebuilding changes the app's ad-hoc signature, and macOS drops the
# Accessibility grant when that happens.  So only rebuild when the source is
# actually newer than the installed binary.
BINARY="$APP_DIR/Contents/MacOS/LayoutSwitcher"
if [[ -x "$BINARY" && "$BINARY" -nt "$SRC_DIR/agent/LayoutSwitcherAgent.swift" ]]; then
    echo "==> LayoutSwitcher.app is up to date (keeping its Accessibility grant)"
else
    echo "==> Building LayoutSwitcher.app"
    [[ -x "$BINARY" ]] && echo "    (rebuilt — you will have to approve Accessibility again)"
    rm -rf "$APP_DIR"
    mkdir -p "$APP_DIR/Contents/MacOS"
    swiftc -O "$SRC_DIR/agent/LayoutSwitcherAgent.swift" -o "$BINARY"
fi

cat > "$APP_DIR/Contents/Info.plist" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>LayoutSwitcher</string>
    <key>CFBundleIdentifier</key><string>$LABEL</string>
    <key>CFBundleName</key><string>LayoutSwitcher</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSUIElement</key><true/>
    <key>LSMinimumSystemVersion</key><string>12.0</string>
</dict>
</plist>
PLIST_EOF

# Ad-hoc signature: Accessibility permission is remembered per signed bundle.
codesign --force --sign - --identifier "$LABEL" "$APP_DIR" >/dev/null 2>&1 || {
    echo "warning: could not ad-hoc sign the app; Accessibility may need re-granting after rebuilds" >&2
}

echo "==> Installing the login agent"
mkdir -p "$(dirname "$PLIST")" "$(dirname "$LOG")"
cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$APP_DIR/Contents/MacOS/LayoutSwitcher</string>
        <string>--key</string><string>$KEY</string>
        <string>--mods</string><string>$MODS</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>StandardOutPath</key><string>$LOG</string>
    <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
PLIST_EOF

launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
# launchd needs a moment to finish tearing the old job down, or the bootstrap
# below fails with "Input/output error".
sleep 1
launchctl bootstrap "gui/$UID" "$PLIST" 2>/dev/null || {
    sleep 2
    launchctl bootstrap "gui/$UID" "$PLIST"
}
sleep 1

echo "==> Status"
launchctl print "gui/$UID/$LABEL" 2>/dev/null | grep -E "state|pid" | head -3 || true
tail -3 "$LOG" 2>/dev/null || true

cat <<EOF

Hotkey: $MODS + $KEY
Log:    $LOG

If macOS has not already asked, approve LayoutSwitcher in
  System Settings > Privacy & Security > Accessibility
The agent picks the permission up immediately; no restart needed.

Then select mistyped text in any app and press the hotkey.
EOF
