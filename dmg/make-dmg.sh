#!/bin/bash
# Builds the styled installer DMG: cloud background, Offprint on the left,
# an Applications shortcut on the right — drag one onto the other.
#
#   dmg/make-dmg.sh <path/to/Offprint.app> <output.dmg>
#
# The window layout is applied by Finder (AppleScript), so this needs a GUI
# session — fine locally and on GitHub's macOS runners.
set -euo pipefail

APP="$1"
OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
VOL="Offprint"
WORK="$(mktemp -d)"
RW="$WORK/rw.dmg"

# Window content is 672×378 pt, matching the background image.
W=672; H=378

mkdir -p "$WORK/src/.background"
cp -R "$APP" "$WORK/src/"
cp "$HERE/background.tiff" "$WORK/src/.background/background.tiff"
ln -s /Applications "$WORK/src/Applications"

# Detach any stale "Offprint" volume so the layout lands on the right one.
if [ -d "/Volumes/$VOL" ]; then hdiutil detach "/Volumes/$VOL" -force >/dev/null || true; fi

hdiutil create -volname "$VOL" -srcfolder "$WORK/src" -fs HFS+ -format UDRW -ov "$RW" >/dev/null
DEV="$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk '/Apple_HFS/ {print $1}')"
sleep 1
# Keep housekeeping folders out of sight, even for people who show hidden files.
rm -rf "/Volumes/$VOL/.fseventsd"
chflags hidden "/Volumes/$VOL/.background"

osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 200 + $W, 120 + $H + 28}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Offprint.app" of container window to {186, 168}
    set position of item "Applications" of container window to {486, 168}
    try
      set position of item ".background" of container window to {900, 700}
    end try
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
APPLESCRIPT

rm -rf "/Volumes/$VOL/.fseventsd"
chmod -Rf go-w "/Volumes/$VOL" || true
sync
hdiutil detach "$DEV" >/dev/null
rm -f "$OUT"
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT" >/dev/null
rm -rf "$WORK"
echo "Created $OUT"
