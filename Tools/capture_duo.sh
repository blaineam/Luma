#!/usr/bin/env bash
#
# Captures Luma on the iPhone Duo: the COVER panel (1398x2034) and the INNER panel
# (2853x2007, landscape when unfolded) — App Store slot APP_IPHONE_DUO. Mirrors the
# iPhone leg of Tools/capture_screenshots.sh (same gated screenshot mode + scene list);
# each scene is shot ONLY on the panel DUO_PLAN (.local-screenshots.conf) assigns it.
#
# PRECONDITION: two booted iPhone Duo simulators, one folded (cover live) and one
# unfolded (inner live). The fold cannot be scripted, so unfold one in Xcode's device
# hub once; this script never boots, reboots or shuts a Duo sim down (that would drop
# the posture). Per-language captures use launch arguments only — the iPhone rig's
# system-language reboot step is intentionally dropped here.
#
# Output: screenshots/iphone-duo-cover/ and screenshots/iphone-duo-inner/ (+ <locale>/
# when CAP_LOCALES is set; default here is English only).
# Partial retakes: CAP_SCENES="02-editor 05-crop", CAP_LOCALES="ko", CAP_SKIP_BASE=1,
# CAP_SKIP_CLEAN=1 (keep existing output dirs).
# Usage: ./Tools/capture_duo.sh
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"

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
export CAP_APP_NAME="Luma"
export CAP_STATUSBAR_STRIP=0.032   # wide panels: keep the OCR leak band shallow
OUT_DIR="$PROJECT_ROOT/screenshots"

# Scenes: "<output-name>:<LumaScreenshotScene value>" — identical to capture_screenshots.sh.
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

# Which panel shows each scene — read from DUO_PLAN (NN:inner|cover) in the conf.
PLAN=()
if [ -f "$PROJECT_ROOT/.local-screenshots.conf" ]; then
    # shellcheck disable=SC1091
    ( source "$PROJECT_ROOT/.local-screenshots.conf" >/dev/null 2>&1; printf '%s\n' "${DUO_PLAN[@]:-}" ) > /tmp/.luma-duo-plan.$$ || true
    while IFS= read -r l; do [ -n "$l" ] && PLAN+=("$l"); done < /tmp/.luma-duo-plan.$$
    rm -f /tmp/.luma-duo-plan.$$
fi
[ "${#PLAN[@]}" -gt 0 ] || { echo "DUO_PLAN missing from .local-screenshots.conf" >&2; exit 1; }
plan_posture() {  # plan_posture <NN-prefix> -> inner|cover|""
    local p
    for p in "${PLAN[@]}"; do [ "${p%%:*}" = "$1" ] && { echo "${p##*:}"; return; }; done
}

luma_wants() { [ -z "${CAP_SCENES:-}" ] || case " $CAP_SCENES " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

# Fails when anything but Luma is running third-party on the sim (wrong-app capture guard).
luma_assert_foreground() {
    local udid="$1" out="$2" others
    others="$(cap_running_apps "$udid" | grep -vx "$BUNDLE_ID" || true)"
    if [ -n "$others" ]; then
        echo "  ✗ $(basename "$out"): foreign app running ($others) — frame discarded" >&2
        rm -f "$out"; return 1
    fi
    if ! cap_running_apps "$udid" | grep -qx "$BUNDLE_ID"; then
        echo "  ✗ $(basename "$out"): Luma is not running — frame discarded" >&2
        rm -f "$out"; return 1
    fi
}

# luma_duo_shot POSTURE SCENE OUT — launch in screenshot mode, capture that panel, verify.
luma_duo_shot() {
    local posture="$1" scene="$2" out="$3" udid settle=2
    udid="$(cap_duo_udid "$posture")"
    # shellcheck disable=SC2206
    local extra=(${CAP_EXTRA_LAUNCH_ARGS:-})
    cap_terminate_foreign "$udid" "$BUNDLE_ID"
    xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
    sleep 0.4
    xcrun simctl launch "$udid" "$BUNDLE_ID" -LumaScreenshotMode 1 -LumaScreenshotScene "$scene" ${extra[@]+"${extra[@]}"} >/dev/null
    # The welcome wall fades its cards in one by one, 1.2 s apart; the Mac is often loaded.
    if [ "$scene" = "welcome" ]; then sleep 11; else sleep 4; fi
    cap_duo_shot "$posture" "$out" "$settle"
    luma_assert_foreground "$udid" "$out"
}

cap_duo_prepare "Luma.xcodeproj" "Luma" "$BUNDLE_ID" "$HOME/Library/Developer/Xcode/DerivedData/luma-shots-duo"

for POSTURE in cover inner; do
    UDID="$(cap_duo_udid "$POSTURE")"
    OUT="$OUT_DIR/iphone-duo-$POSTURE"
    # A partial run (CAP_SCENES / CAP_SKIP_BASE / CAP_SKIP_CLEAN) retakes frames in place.
    [ -z "${CAP_SCENES:-}${CAP_SKIP_BASE:-}${CAP_SKIP_CLEAN:-}" ] && rm -rf "$OUT"
    mkdir -p "$OUT"
    echo "==> Duo $POSTURE ($UDID)"

    capture_scenes() {  # capture_scenes <out-dir>
        local dir="$1" sc name scene num
        mkdir -p "$dir"
        for sc in "${SCENES[@]}"; do
            name="${sc%%:*}"; scene="${sc##*:}"; num="${name%%-*}"
            [ "$(plan_posture "$num")" = "$POSTURE" ] || continue
            luma_wants "$name" || continue
            luma_duo_shot "$POSTURE" "$scene" "$dir/$name.png"
        done
    }

    unset CAP_EXTRA_LAUNCH_ARGS
    [ -n "${CAP_SKIP_BASE:-}" ] || capture_scenes "$OUT"
    # Localized sets (CAP_LOCALES=big8 or a space list) -> <rawKey>/<locale>/. Launch args only.
    for LOCALE in $(cap_locales); do
        echo "  — locale $LOCALE"
        export CAP_EXTRA_LAUNCH_ARGS="$(cap_locale_args "$LOCALE")"
        capture_scenes "$OUT/$LOCALE"
        unset CAP_EXTRA_LAUNCH_ARGS
    done
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
done
echo "✓ Duo captures: $OUT_DIR/iphone-duo-{cover,inner}"
