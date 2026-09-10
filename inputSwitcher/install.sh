#!/bin/bash
#
# install.sh — build and install the layout switcher.
#
#   ./install.sh              install into ~/.local/bin and build the key map
#   ./install.sh --uninstall  remove the binaries and the cached map
#   PREFIX=/usr/local ./install.sh    install somewhere else
#
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/src"
PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX/bin"
MAP_FILE="$HOME/.cache/layout_mappings.json"
GENMAP="$BIN_DIR/layout-genmap"
SWITCH="$BIN_DIR/layout-switch"
SELECTION="$BIN_DIR/layout-switch-selection"

if [[ "${1:-}" == "--uninstall" ]]; then
    rm -f "$GENMAP" "$SWITCH" "$SELECTION" "$MAP_FILE"
    echo "Removed $GENMAP, $SWITCH, $SELECTION and $MAP_FILE."
    "$SRC_DIR/install_hotkey.py" --uninstall 2>/dev/null || true
    exit 0
fi

command -v swiftc >/dev/null || {
    echo "swiftc not found. Install the Xcode Command Line Tools: xcode-select --install" >&2
    exit 1
}
command -v /usr/bin/python3 >/dev/null || {
    echo "/usr/bin/python3 not found. Install the Xcode Command Line Tools: xcode-select --install" >&2
    exit 1
}

mkdir -p "$BIN_DIR"

echo "==> Compiling the map generator"
swiftc -O "$SRC_DIR/generate_map.swift" -o "$GENMAP"

echo "==> Installing the converter"
install -m 755 "$SRC_DIR/convert_layout.py" "$SWITCH"
# Pin the interpreter: Shortcuts runs with a bare PATH that may not find python3.
/usr/bin/sed -i '' '1s|.*|#!/usr/bin/python3|' "$SWITCH"
install -m 755 "$SRC_DIR/switch_selection.sh" "$SELECTION"

echo "==> Building the key map"
"$GENMAP"

echo "==> Checking the map"
"$SWITCH" --selftest

cat <<EOF

Installed:
  $GENMAP
  $SWITCH
  $SELECTION
  $MAP_FILE

Try it:
  echo "Ghbdit" | $SWITCH

Next, install the hotkey (Ctrl+Opt+Cmd+L by default):
  $SRC_DIR/install_hotkey.py
EOF
