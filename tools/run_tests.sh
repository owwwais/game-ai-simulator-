#!/usr/bin/env bash
# Runs the headless test suite. Fails on parse/script errors as well as test failures.
# Usage: tools/run_tests.sh [filter]
set -uo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$PATH"

ERR_PATTERN="SCRIPT ERROR|Parse Error|Failed to load script|Compile Error"
LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT

# 1) Import step: rebuilds the class cache and catches parse errors.
godot --headless --import >"$LOG" 2>&1 || true
if grep -qE "$ERR_PATTERN" "$LOG"; then
  echo "❌ Import/parse errors:"
  grep -E -A3 "$ERR_PATTERN" "$LOG"
  exit 1
fi

# 2) Tests.
godot --headless --script res://tests/test_runner.gd -- "${1:-}" >"$LOG" 2>&1
CODE=$?
cat "$LOG"
if grep -qE "$ERR_PATTERN" "$LOG"; then
  echo "❌ Script errors during tests"
  exit 1
fi
exit $CODE
