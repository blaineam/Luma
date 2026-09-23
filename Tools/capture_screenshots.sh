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

# Partial retakes: CAP_DEVICES="iphone-6.9", CAP_SCENES="01-welcome",
# CAP_LOCALES="ko pt-BR", CAP_SKIP_BASE=1 (skip the English set).
luma_wants() { [ -z "${CAP_SCENES:-}" ] || case " $CAP_SCENES " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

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

# The Dynamic Island shows up in a simulator screenshot only mid-animation
# (a system activity collapsing), and then it is a black blob in the status
# bar. Luma's status bar is always light, so a dark pixel at the island's
# centre means the frame is junk. iPhone only; iPad has no island.
luma_island_dark() {
    python3 - "$1" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert('L'); w, h = im.size
if w > h * 0.6: sys.exit(1)          # iPad: no island
px = [im.getpixel((int(w * f), int(h * 0.030))) for f in (0.45, 0.5, 0.55)]
sys.exit(0 if max(px) < 60 else 1)
PY
}

# luma_shot UDID SCENE OUT — launch, capture, verify; retries a frame that
# caught the island mid-animation.
luma_shot() {
    local udid="$1" scene="$2" out="$3" try settle=4.0
    # The welcome wall fades its cards in one by one, 1.2 s apart; at 4 s a
    # tall iPad screen was two-thirds blank.
    [ "$scene" = "welcome" ] && settle=11.0
    for try in 1 2 3; do
        luma_launch "$udid" "$scene"
        cap_screenshot "$udid" "$out" "$settle"
        luma_assert_foreground "$udid" "$out"
        luma_island_dark "$out" || return 0
        echo "  ↻ $(basename "$out"): Dynamic Island in frame, retaking" >&2
    done
    echo "  ✗ $(basename "$out"): island still in frame after 3 tries" >&2
    rm -f "$out"; return 1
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
    case " ${CAP_DEVICES:-$OUTPUT_KEY} " in *" $OUTPUT_KEY "*) ;; *) continue ;; esac
    # A partial run (CAP_SCENES / CAP_SKIP_BASE / CAP_DEVICES) retakes frames
    # in place; only a full run starts this device from empty.
    [ -z "${CAP_SCENES:-}${CAP_SKIP_BASE:-}" ] && rm -rf "$DEVICE_OUT"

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

    [ -n "${CAP_SKIP_BASE:-}" ] || for sc in "${SCENES[@]}"; do
        name="${sc%%:*}"; scene="${sc##*:}"
        luma_wants "$name" || continue
        luma_shot "$UDID" "$scene" "$DEVICE_OUT/$name.png"
    done


    # Localized captures, every scene per locale → <rawKey>/<locale>/
    if [ -n "$(cap_locales)" ]; then
        for LOCALE in $(cap_locales); do
            echo "  — locale $LOCALE"
            mkdir -p "$DEVICE_OUT/$LOCALE"
            export CAP_EXTRA_LAUNCH_ARGS="$(cap_locale_args "$LOCALE")"
            for sc in "${SCENES[@]}"; do
                lname="${sc%%:*}"; lscene="${sc##*:}"
                luma_wants "$lname" || continue
                luma_shot "$UDID" "$lscene" "$DEVICE_OUT/$LOCALE/$lname.png"
            done
            unset CAP_EXTRA_LAUNCH_ARGS
        done
    fi

    cap_teardown "$UDID" "$BUNDLE_ID"
done

echo ""
echo "==> Done. Raw screenshots in: $OUT_DIR"
ls -la "$OUT_DIR"/*/* 2>/dev/null || true
