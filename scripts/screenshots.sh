#!/usr/bin/env bash
# Real screenshots of BOB's own window for the README (assets/screenshots/). Opens the app you pass, switches
# panels with BOB's own shortcuts (⌘1 to ⌘8) only while BOB is the frontmost app, and captures just BOB's window
# (no desktop, no other app). Needs Screen Recording and Accessibility for your terminal.
# Usage: scripts/screenshots.sh /path/to/BOB.app
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:?usage: screenshots.sh /path/to/BOB.app}"
OUT=assets/screenshots; mkdir -p "$OUT"
open "$APP"; sleep 4
front() { osascript -e 'tell application "System Events" to get name of first process whose frontmost is true'; }
[ "$(front)" = "bob" ] || { osascript -e 'tell application "bob" to activate'; sleep 1; }
[ "$(front)" = "bob" ] || { echo "BOB is not frontmost; stopping" >&2; exit 1; }
wid() { swift scripts/window-id.swift BOB; }
i=1
for name in overview ghost-text selection-actions voice-dictation brains personalize statistics settings; do
  [ "$(front)" = "bob" ] || { echo "BOB lost focus; stopping" >&2; exit 1; }
  osascript -e "tell application \"System Events\" to keystroke \"$i\" using command down"; sleep 1.5
  screencapture -o -x -l "$(wid)" "$OUT/$name.png"; echo "wrote $OUT/$name.png"
  i=$((i+1))
done
