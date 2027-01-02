#!/usr/bin/env bash
# What a test machine lacks. The Miller Suite list is private and the project names it: an empty one is enough for the tests.
set -euo pipefail
[ -f Luma/Suite/MillerSuiteRegistry.json ] || echo '{}' > Luma/Suite/MillerSuiteRegistry.json
