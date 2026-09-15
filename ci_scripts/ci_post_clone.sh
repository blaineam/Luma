#!/bin/bash
# Xcode Cloud post-clone for Luma.
#
# This repo commits its .xcodeproj, so nothing has to be generated here. The only
# job of this script is to stop runs that a docs-only push should never have
# started in the first place.
set -euo pipefail

# ---- explicit skip marker -------------------------------------------------
# Xcode Cloud has no built-in "skip this commit" condition, so a source commit
# always starts a run — and every run that reaches the end UPLOADS A BUILD,
# consuming an App Store Connect build number. During a local iteration loop
# that is pure waste (and the daily upload cap is real), so `[ci skip]` in the
# commit subject stops the run here.
#
# Use it for work that is going to the device via devicectl, not to TestFlight.
__REPO_FOR_MSG="${CI_PRIMARY_REPOSITORY_PATH:-$(pwd)}"
__MESSAGE="$(cd "$__REPO_FOR_MSG" && git log -1 --pretty=%B 2>/dev/null || true)"
case "$__MESSAGE" in
    *"[ci skip]"*|*"[skip ci]"*)
        echo "=============================================================="
        echo "  BUILD SKIPPED — this is NOT a failure."
        echo "  The commit message asks for it:"
        printf '%s\n' "$__MESSAGE" | head -3 | sed 's/^/    /'
        echo "  Remove the marker to cut an App Store Connect build."
        echo "=============================================================="
        exit 1
        ;;
esac
# ---- end explicit skip marker ---------------------------------------------

# ---- docs-only guard ------------------------------------------------------
# Mirrors the workflow's Files-and-Folders start condition in App Store Connect
# (that filter is the real gate; this is belt-and-braces for what it misses).
# If EVERY file changed in this commit is docs / screenshots / store metadata,
# there is nothing to build.
#
# NOTE: exiting non-zero is the ONLY way to stop an Xcode Cloud run early. A run
# that ends with the banner below is a DELIBERATE SKIP, not a broken build.
__REPO="${CI_PRIMARY_REPOSITORY_PATH:-$(pwd)}"
if ( cd "$__REPO" && git rev-parse HEAD~1 >/dev/null 2>&1 ); then
    __CHANGED="$(cd "$__REPO" && git diff --name-only HEAD~1 HEAD || true)"
    __RELEVANT="$(printf '%s\n' "$__CHANGED" | grep -vE '(^|/)(docs|screenshots|appstore|AppStore|Documentation|\.claude)/|\.(md|monkr)$|(^|/)(\.local-ci\.conf|\.local-screenshots\.conf|knox\.config\.mjs|soren\.config\.mjs|changelog\.txt|build\.log)$' || true)"
    if [ -n "$__CHANGED" ] && [ -z "$__RELEVANT" ]; then
        echo "=============================================================="
        echo "  BUILD SKIPPED — this is NOT a failure."
        echo "  Every file in this commit is docs/screenshots/metadata:"
        printf '%s\n' "$__CHANGED" | sed 's/^/    /'
        echo "  Nothing here affects the app binary, so the run stops now"
        echo "  instead of burning compute minutes and uploading a build."
        echo "=============================================================="
        exit 1
    fi
fi
# ---- end docs-only guard --------------------------------------------------
echo "=== Luma: post-clone complete (build-relevant changes present) ==="
