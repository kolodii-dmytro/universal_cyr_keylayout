#!/bin/bash
#
# switch_selection.sh — convert the text selected in ANY app, in place.
#
# Copies the selection, converts it, pastes the result back, then restores the
# previous clipboard.  Whatever runs this (Shortcuts, a hotkey app, Terminal)
# needs Accessibility permission, because it sends Cmd+C and Cmd+V.
#
# Use this when the Quick Action route cannot replace the selection in the app
# you care about.  See README.md.
#
set -euo pipefail

SWITCH="${SWITCH:-$HOME/.local/bin/layout-switch}"
RESTORE_CLIPBOARD="${RESTORE_CLIPBOARD:-1}"
COPY_TIMEOUT="${COPY_TIMEOUT:-1.0}"   # seconds to wait for the copy to land

key() { /usr/bin/osascript -e "tell application \"System Events\" to keystroke \"$1\" using command down"; }

saved="$(pbpaste 2>/dev/null || true)"

# Clear the clipboard first, so an empty selection is detectable instead of
# silently re-converting whatever was copied earlier.
printf '' | pbcopy
key c

deadline=$(/usr/bin/python3 -c "import time,sys; print(time.time()+float(sys.argv[1]))" "$COPY_TIMEOUT")
text=""
while :; do
    text="$(pbpaste 2>/dev/null || true)"
    [ -n "$text" ] && break
    if [ "$(/usr/bin/python3 -c "import time,sys; print(int(time.time()>float(sys.argv[1])))" "$deadline")" = "1" ]; then
        break
    fi
    /bin/sleep 0.02
done

if [ -z "$text" ]; then
    printf '%s' "$saved" | pbcopy
    echo "Nothing selected (or the app did not answer Cmd+C in ${COPY_TIMEOUT}s)." >&2
    exit 1
fi

printf '%s' "$text" | "$SWITCH" | pbcopy
key v

if [ "$RESTORE_CLIPBOARD" = "1" ]; then
    # Let the paste consume the clipboard before putting the old value back.
    /bin/sleep 0.3
    printf '%s' "$saved" | pbcopy
fi
