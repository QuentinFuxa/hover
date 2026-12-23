#!/bin/bash
# Try a change in Hover (docs/development.md).
#   scripts/dev.sh [--take]          build and open it
#   scripts/dev.sh [--take] "TASK"   build it, run the task on this screen, report, quit
# --take quits the Hover of another worktree first.
set -euo pipefail
cd "$(dirname "$0")/.."
TAKE=
[ "${1:-}" = --take ] && { TAKE=--take; shift; }
case "${1:-}" in -*) sed -n '2,5s/^# //p' "$0" >&2; exit 2 ;; esac
TASK=${1:-}
APP=$PWD/build/Hover.app

scripts/quit.sh --check $TAKE
HOVER_DEBUG=1 scripts/build.sh
scripts/quit.sh $TAKE
RUN=$PWD/build/Dev/$(date +%Y%m%d-%H%M%S)
mkdir -p "$RUN"
OPEN=(--env HOVER_LOG_ROOT="$RUN")
[ -z "$TASK" ] || OPEN+=(--env HOVER_TASK="$TASK")
open "${OPEN[@]}" "$APP" --args -logLevel debug
[ -n "$TASK" ] || exit 0
trap 'pkill -f "^$APP/Contents/MacOS/Hover" || true' EXIT
python3 scripts/dev-report.py "$RUN" "$(git branch --show-current)"
