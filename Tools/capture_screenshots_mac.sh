#!/usr/bin/env bash
# Luma macOS (Mac Catalyst) App Store screenshots (APP_DESKTOP).
# Luma already has a gated screenshot mode (-LumaScreenshotMode, scenes
# welcome|editor) that loads bundled sample photos. This builds the Catalyst
# variant, ad-hoc-signs it, captures the app window, and composites it on a
# dark gradient (shared/window-on-gradient.swift). Needs an unlocked, awake
# display. Prepare-only (Luma's live macOS version has no editable ASC version).
set -uo pipefail
cd "$(dirname "$0")/.."
SHARED="$(cd ../../_shared/screenshots && pwd)"
BUNDLE=com.blainemiller.Luma
# The same eight the iPhone and iPad rigs shoot. The Mac app is the same
# Catalyst binary and honours the same scene names, so there was never a
# reason for its listing to show two pictures while the others showed eight.
SCENES=(welcome editor adjust masks crop retouch curves culling subject)
GRAD=(141622 23263a 2b2440)
# OUTSIDE the iCloud-synced tree. In-repo DerivedData gets Finder metadata
# stamped on it by iCloud, and codesign refuses to sign a bundle carrying it
# ("resource fork, Finder information, or similar detritus not allowed") —
# which is what stopped this rig building at all. The iPhone rig has kept its
# DerivedData in /tmp for the same reason.
DD=/tmp/luma-mac-shots-dd

LOCKED=$(swift - <<'SWIFT' 2>/dev/null
import CoreGraphics;import Foundation
if let d=CGSessionCopyCurrentDictionary() as? [String:Any]{print(d["CGSSessionScreenIsLocked"] as? Int ?? 0)}else{print(0)}
SWIFT
)
[ "$LOCKED" = "1" ] && { echo "✗ screen LOCKED"; exit 1; }

echo "• Building (Mac Catalyst)…"
# Errors are fatal here. They used to be swallowed — `|| true` with stderr
# to /dev/null — so a build that produced nothing still reached the capture
# loop, failed every scene, printed "Done" and exited 0. A rig that reports
# success with no pictures is worse than one that fails.
if ! xcodebuild -project "Luma.xcodeproj" -scheme Luma \
  -destination "platform=macOS,variant=Mac Catalyst,arch=arm64" -configuration Debug \
  -derivedDataPath "$DD" -allowProvisioningUpdates build > "$DD.log" 2>&1; then
  echo "✗ Catalyst build failed — see $DD.log" >&2
  grep -E "error:" "$DD.log" | head -5 >&2
  exit 1
fi
SRC=$(find "$DD/Build/Products/" -name "*.app" -path "*maccatalyst*" | head -1)
[ -n "$SRC" ] || { echo "✗ built, but no Mac Catalyst .app under $DD" >&2; exit 1; }
CLEAN=/tmp/Luma-shots.app
rm -rf "$CLEAN"; ditto --norsrc --noextattr --noacl "$SRC" "$CLEAN"
codesign --force --deep --sign - "$CLEAN" >/dev/null 2>&1
WIN=/tmp/luma_winongrad; swiftc -O "$SHARED/window-on-gradient.swift" -o "$WIN" 2>/dev/null

OUT=docs/appstore-screenshots/mac; mkdir -p "$OUT/raw"
caffeinate -d -i -t 200 & CAFF=$!
findwid(){ swift - <<'SWIFT' 2>/dev/null
import CoreGraphics;import Foundation
let info=(CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String:Any]]) ?? []
var best=0;var ba:CGFloat=0
for w in info { guard (w[kCGWindowOwnerName as String] as? String)?.contains("Luma")==true,(w[kCGWindowLayer as String] as? Int ?? -1)==0 else{continue}
 let b=w[kCGWindowBounds as String] as? [String:CGFloat] ?? [:];let a=(b["Width"] ?? 0)*(b["Height"] ?? 0);if a>ba{ba=a;best=w[kCGWindowNumber as String] as? Int ?? 0}}
print(best)
SWIFT
}
i=1
for scene in "${SCENES[@]}"; do printf -v n "%02d" "$i"
  pkill -9 -f "Luma-shots.app/Contents/MacOS" 2>/dev/null; sleep 1
  caffeinate -u -t 2
  open -n "$CLEAN" --args -LumaScreenshotMode 1 -LumaScreenshotScene "$scene"
  sleep 8; osascript -e "tell application id \"$BUNDLE\" to activate" 2>/dev/null; caffeinate -u -t 2; sleep 2
  WID=$(findwid)
  [ -n "$WID" ] && [ "$WID" != "0" ] || { echo "✗ $n-$scene: no Luma window on screen" >&2; exit 1; }
  screencapture -o -l"$WID" "$OUT/raw/$n-$scene.png" 2>/dev/null
  "$WIN" "$OUT/raw/$n-$scene.png" 2880 1800 "${GRAD[0]}" "${GRAD[1]}" "${GRAD[2]}" 0.82 "$OUT/$n-$scene.png" >/dev/null \
    || { echo "✗ $n-$scene: compositing failed" >&2; exit 1; }
  echo "  ✓ $n-$scene"
  i=$((i+1)); done
kill $CAFF 2>/dev/null; pkill -9 -f "Luma-shots.app/Contents/MacOS" 2>/dev/null
echo "• Done → $OUT"
