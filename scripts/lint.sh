#!/bin/bash
# Style checks: Swift (swift-format), Python (ruff) and the bench's JavaScript (Prettier).
#   scripts/lint.sh         check, as CI does
#   scripts/lint.sh --fix   format and fix in place
set -euo pipefail
cd "$(dirname "$0")/.."
ruff() { if command -v uvx >/dev/null; then uvx ruff@0.14.0 "$@"; else pipx run ruff==0.14.0 "$@"; fi; }
prettier() { (cd bench/general && npx --yes prettier@3.6.2 "$@" '*.mjs' 'ui/*.mjs' '*.d.ts'); }
swift_files() { git ls-files -z '*.swift'; }
python_files() { git ls-files -z '*.py'; }
if [[ "${1:-}" == --fix ]]; then
    swift_files | xargs -0 swift format -i --configuration .swift-format
    python_files | xargs -0 bash -c "$(declare -f ruff); ruff check --fix \"\$@\"; ruff format \"\$@\"" _
    prettier --write
else
    swift_files | xargs -0 swift format lint --strict --configuration .swift-format
    python_files | xargs -0 bash -c "$(declare -f ruff); ruff check \"\$@\" && ruff format --check \"\$@\"" _
    prettier --check
fi
