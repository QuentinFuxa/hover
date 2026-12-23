#!/bin/bash
# Make the spoken requests of the end-to-end bench (bench/e2e, bench/e2e-holdout) with this Mac's voices.
# The recordings are not in the repository. Files already there are kept.
set -euo pipefail
cd "$(dirname "$0")"
for dir in e2e e2e-holdout; do
    # samantha-00.aiff: the voice is in the file name.
    python3 -c '
import json, sys
for c in json.load(open(sys.argv[1])):
    print(c["audio"].split("-")[0].capitalize(), c["audio"], c["request"], sep="\t")' "$dir/cases.json" |
        while IFS=$'\t' read -r voice file text; do
            [[ -e "$dir/$file" ]] || say -v "$voice" -o "$dir/$file" "$text" </dev/null
        done
done
echo "$(ls e2e/*.aiff e2e-holdout/*.aiff | wc -l | tr -d ' ') recordings ready"
