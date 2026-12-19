#!/bin/bash
# Fast pre-PR checks. Runs on macOS and on Linux cloud sessions from a fresh clone.
# swift format lint runs wherever the toolchain has it; the package imports os and the
# system SQLite3 module, so swift build and swift test run on macOS only.
set -uo pipefail
cd "$(dirname "$0")/.."

FAILED=()
run() { local name="$1"; shift; echo "== $name"; "$@" || FAILED+=("$name"); }

if command -v swift >/dev/null 2>&1 && swift format --version >/dev/null 2>&1; then
  run "swift format lint" swift format lint --strict --recursive Package.swift Sources Tests
else
  echo "== swift format lint: skipped (no swift format in this toolchain)"
fi
run "fuzz harness parses" python3 -c 'import ast; ast.parse(open("Tools/fuzz.py").read())'

if [ "$(uname)" = "Darwin" ] && command -v swift >/dev/null 2>&1; then
  SLOT_RUN="$HOME/Developer/Projects/personal-plugins/plugins/apple-development/skills/apple-dev/build-slots/scripts/slot-run.sh"
  if [ -x "$SLOT_RUN" ]; then run "swift test" "$SLOT_RUN" Envelope swift test -q; else run "swift test" swift test -q; fi
else
  echo "== swift build and swift test: skipped on Linux (the package imports os and SQLite3 from the macOS SDK)"
fi

if [ ${#FAILED[@]} -gt 0 ]; then
  printf 'Failed checks:\n'; printf '  - %s\n' "${FAILED[@]}"; exit 1
fi
echo "All checks passed"
