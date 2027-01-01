#!/bin/bash
# Puts Ledge.app in Applications and opens it. Run it again to update.
set -euo pipefail
cd "$(dirname "$0")"
ID=local.ledge

if [ "$(uname)" != Darwin ]; then
  echo "This installs a Mac app: run it on your Mac."
  exit 1
fi
if [ ! -d Ledge.app ]; then
  echo "Ledge.app isn't here, so building it first."
  ./build.sh
fi

FOLDER=/Applications
[ -w "$FOLDER" ] || { FOLDER="$HOME/Applications"; mkdir -p "$FOLDER"; }
DEST="$FOLDER/Ledge.app"

if [ -e "$DEST" ]; then
  # Only ever replace Ledge itself.
  FOUND=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist" 2>/dev/null || true)
  if [ "$FOUND" != "$ID" ]; then
    echo "$DEST is a different app. Move it away first, then run this again."
    exit 1
  fi
  pkill -x Ledge 2>/dev/null || true
  sleep 1
  rm -rf "$DEST"
  # macOS ties the Accessibility permission to one exact build. Clearing the old entry makes it ask
  # again, instead of showing a switch that is on and does nothing.
  tccutil reset Accessibility "$ID" >/dev/null 2>&1 || true
fi

ditto Ledge.app "$DEST"
# macOS marks everything that was downloaded, and won't open an app without an Apple developer
# signature while the mark is there. This removes it from Ledge, and from nothing else.
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
open "$DEST"
echo "Ledge is in $FOLDER and running. Look for the trackpad icon in the menu bar."
