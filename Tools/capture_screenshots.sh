#!/usr/bin/env bash
#
# Captures App Store screenshots for Luma from dedicated iPhone 17 Pro Max and
# iPad Pro 13-inch simulators, in English and every listing locale. Drives the app via its gated screenshot mode
# (`-LumaScreenshotMode` + `-LumaScreenshotScene`) so it shows bundled sample
# photos (no Photo Library prompt, no personal photos) and lands on each scene.
#
# Shared boilerplate lives in Apps/_shared/screenshots/capture-lib.sh.
#
# Usage: ./Tools/capture_screenshots.sh

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"

# Locate Apps/_shared by ascending (robust to repo nesting depth).
SHARED=""
d="$PROJECT_ROOT"
while [ "$d" != "/" ]; do
    if [ -d "$d/_shared/screenshots" ]; then SHARED="$d/_shared"; break; fi
    d="$(dirname "$d")"
done
[ -n "$SHARED" ] || { echo "could not locate _shared" >&2; exit 1; }
# shellcheck disable=SC1091
source "$SHARED/screenshots/capture-lib.sh"

BUNDLE_ID="com.blainemiller.Luma"
# iPadOS prints the FOREGROUND app's own name in the status bar — name it so
# the OCR leak guard only rejects OTHER apps' names (Luma iPad legs were
# false-positiving on their own name).
export CAP_APP_NAME="Luma"
# Narrow the OCR leak-guard band (Kern precedent): its editor's "Styles" label sits high enough to enter the default 6% strip on iPad.
export CAP_STATUSBAR_STRIP=0.032
SCHEME="Luma"
PROJECT="Luma.xcodeproj"

# DEDICATED simulators, "<sim name>|<device type>|<raw key>". Never the stock
# "iPhone 17 Pro Max": other apps' rigs share those, and on 2026-09-18 another
# app (a debt tracker, launched on the same device mid-run) was captured as
# Luma's Japanese 03-adjust and shipped in the live 2.0.1 listing. A sim with
# Luma as its only third-party app cannot show anything else.
DEVICES=(
    "Luma Store iPhone 17 Pro Max|iPhone 17 Pro Max|iphone-6.9"
    "Luma Store iPad Pro 13-inch (M4)|iPad Pro 13-inch (M4)|ipad-13"
)

# Locales: every listing locale by default. A <rawKey>/<locale>/ dir uploads
# as that locale's COMPLETE set, so each one gets every scene below.
export CAP_LOCALES="${CAP_LOCALES:-big8}"

# luma_sim NAME TYPE -> udid of the dedicated sim, created on first use.
luma_sim() {
    local name="$1" type="$2" udid
    udid=$(xcrun simctl list devices -j | python3 -c "
import json, sys
for devs in json.load(sys.stdin)['devices'].values():
    for d in devs:
        if d['name'] == sys.argv[1] and d.get('isAvailable', True):
            print(d['udid']); sys.exit(0)
" "$name")
    if [ -z "$udid" ]; then
        udid=$(xcrun simctl create "$name" "$type" "$(cap_pick_runtime)")
    fi
    echo "$udid"
}

# Uninstall every third-party app except Luma, so nothing else can come
# to the front while the rig shoots.
luma_scrub_sim() {
    local udid="$1" bid
    for bid in $(xcrun simctl listapps "$udid" 2>/dev/null | plutil -convert json -o - - 2>/dev/null \
        | python3 -c "import json,sys; d=json.load(sys.stdin); print('\n'.join(k for k,v in d.items() if v.get('ApplicationType')=='User'))"); do
        [ "$bid" = "$BUNDLE_ID" ] && continue
        echo "  removing foreign app $bid from the capture sim" >&2
        xcrun simctl uninstall "$udid" "$bid" >/dev/null 2>&1 || true
    done
}

# Fails when anything but Luma is running third-party on the sim — the shape
# of the wrong-app capture. Checked after EVERY frame.
luma_assert_foreground() {
    local udid="$1" out="$2" others
    others="$(cap_running_apps "$udid" | grep -vx "$BUNDLE_ID" || true)"
    if [ -n "$others" ]; then
        echo "  ✗ $(basename "$out"): foreign app running ($others) — frame discarded" >&2
        rm -f "$out"
        return 1
    fi
    if ! cap_running_apps "$udid" | grep -qx "$BUNDLE_ID"; then
        echo "  ✗ $(basename "$out"): Luma is not running — frame discarded" >&2
        rm -f "$out"
        return 1
    fi
}

OUT_DIR="$PROJECT_ROOT/screenshots"

# Scenes: "<output-name>:<LumaScreenshotScene value>"
SCENES=(
    "01-welcome:welcome"
    "02-editor:editor"
    "03-adjust:adjust"
    "04-masks:masks"
    "05-crop:crop"
    "06-retouch:retouch"
    "07-curves:curves"
    "08-culling:culling"
    "09-subject:subject"
)

# Launch Luma in screenshot mode on a given scene (two launch args).
luma_launch() {
    local udid="$1" scene="$2"
    xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
    sleep 0.4
    # shellcheck disable=SC2206
    local extra=(${CAP_EXTRA_LAUNCH_ARGS:-})
    xcrun simctl launch "$udid" "$BUNDLE_ID" -LumaScreenshotMode 1 -LumaScreenshotScene "$scene" ${extra[@]+"${extra[@]}"} >/dev/null
}

for entry in "${DEVICES[@]}"; do
    IFS='|' read -r DEVICE_NAME DEVICE_TYPE OUTPUT_KEY <<< "$entry"
    DEVICE_OUT="$OUT_DIR/$OUTPUT_KEY"
    rm -rf "$DEVICE_OUT"   # clear only this device's captures, not siblings

    echo ""
    echo "==> $DEVICE_NAME"
    UDID="$(luma_sim "$DEVICE_NAME" "$DEVICE_TYPE")"
    echo "  UDID: $UDID"
    cap_boot "$UDID"
    luma_scrub_sim "$UDID"
    cap_clean_statusbar "$UDID"

    echo "  Building…"
    cap_build_install "$UDID" "$PROJECT" "$SCHEME" "$BUNDLE_ID" \
        "/tmp/luma-shots-dd-$OUTPUT_KEY"

    for sc in "${SCENES[@]}"; do
        name="${sc%%:*}"; scene="${sc##*:}"
        luma_launch "$UDID" "$scene"
        cap_screenshot "$UDID" "$DEVICE_OUT/$name.png" 4.0
        luma_assert_foreground "$UDID" "$DEVICE_OUT/$name.png"
    done


    # Localized captures, every scene per locale → <rawKey>/<locale>/
    if [ -n "$(cap_locales)" ]; then
        for LOCALE in $(cap_locales); do
            echo "  — locale $LOCALE"
            mkdir -p "$DEVICE_OUT/$LOCALE"
            export CAP_EXTRA_LAUNCH_ARGS="$(cap_locale_args "$LOCALE")"
            for sc in "${SCENES[@]}"; do
                lname="${sc%%:*}"; lscene="${sc##*:}"
                luma_launch "$UDID" "$lscene"
                cap_screenshot "$UDID" "$DEVICE_OUT/$LOCALE/$lname.png" 4.0
                luma_assert_foreground "$UDID" "$DEVICE_OUT/$LOCALE/$lname.png"
            done
            unset CAP_EXTRA_LAUNCH_ARGS
        done
    fi

    cap_teardown "$UDID" "$BUNDLE_ID"
done

echo ""
echo "==> Done. Raw screenshots in: $OUT_DIR"
ls -la "$OUT_DIR"/*/* 2>/dev/null || true
