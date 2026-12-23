#!/bin/bash
# Finder launcher. Offline only.
set -euo pipefail
cd "$(dirname "$0")/.."
before=$(readlink build/Regression/latest-replay || true)
status=0
scripts/test.sh || status=$?
after=$(readlink build/Regression/latest-replay || true)
if [[ -n "$after" && "$after" != "$before" && -f build/Regression/latest-replay/index.html ]]; then
    open "$PWD/build/Regression/latest-replay/index.html"
fi
exit "$status"
