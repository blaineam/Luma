#!/bin/zsh
# Thin wrapper around the shared screenshot pipeline.
# Ascends to find the Apps/_shared dir (works at any repo nesting depth).
d="${0:A:h}"
while [[ "$d" != "/" && ! -d "$d/_shared/screenshots" ]]; do d="${d:h}"; done
exec "$d/_shared/update-screenshots.sh" "$@"
