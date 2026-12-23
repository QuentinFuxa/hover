#!/bin/bash
# Called by scripts/test.sh with the freshly compiled debug build.
set -euo pipefail
cd "$(dirname "$0")/../.."
dir=bench/regression
out=.build/swiftc/debug
live=no
native=no
base=$dir
while [[ $# -gt 0 ]]; do
    case "$1" in
      --live) live=yes ;;
      --native) native=yes ;;
      --compare) base=${2:?Missing reference directory}; shift ;;
      *) echo "Use scripts/test.sh [--native] [--live] [--compare DIRECTORY]" >&2; exit 2 ;;
    esac
    shift
done
if [[ "$base" != "$dir" && "$live" != yes ]]; then
    echo "Use --compare with --live. Local replay always checks the bundled reference." >&2; exit 2
fi
"$dir/build.sh" "$out"
exe="$out/Regression"
"$exe" --check "$dir/tasks.tsv"
python3 -B "$dir/test_report.py"
reports="$PWD/build/Regression"
mkdir -p "$reports"
rev=$(git rev-parse --short HEAD 2>/dev/null || echo local)
if ! git diff --quiet HEAD -- Sources; then rev="$rev-local"; fi
run_suite() {
    local mode=$1 baseline=$2 dest status=0 model=""
    if [[ "$mode" == live ]]; then model=',"model":"holo4-27b"'; fi
    dest=$(mktemp -d "$reports/$(date -u +%Y%m%dT%H%M%SZ)-$rev-$mode.XXXXXX")
    printf '{"date":"%s","revision":"%s"%s}\n' "$(date -u '+%Y-%m-%d %H:%M UTC')" "$rev" "$model" > "$dest/run.json"
    if [[ "$mode" == live ]]; then
        "$exe" --live "$dir/tasks.tsv" >"$dest/results.jsonl"
    else
        "$exe" --replay "$dir/tasks.tsv" "$dir/reference.jsonl" >"$dest/results.jsonl"
    fi
    mkdir "$dest/screens"
    "$exe" --preview "$dir/tasks.tsv" "$dest/results.jsonl" "$dest/screens"
    python3 "$dir/report.py" "$dest" --mode "$mode" --baseline "$baseline" || status=$?
    if [[ -s "$dest/index.html" && -s "$dest/results.json" ]]; then
        ln -sfn "$(basename "$dest")" "$reports/latest-$mode"
    fi
    return "$status"
}
run_suite replay "$dir"
if [[ "$native" == yes ]]; then
    bench/steps/local.sh
    bench/hybrid/window.sh
    bench/hybrid/window.sh --panel
    bench/hybrid/window.sh --hit-test
fi
if [[ "$live" == yes ]]; then
    # Resolve symlinks before updating latest-live, allowing comparison to the previous run.
    baseline=$(cd "$base" && pwd -P)
    run_suite live "$baseline"
fi
