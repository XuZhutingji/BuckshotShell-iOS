#!/usr/bin/env bash
# S0 self-check: export test.pck, then run the shell headless twice:
#  1) without a pack  -> import-help UI marker
#  2) with test.pck   -> pack mounts, test scene runs, button count = 3
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"
mkdir -p "$ROOT/logs"
bash "$ROOT/tools/build-test-pck.sh"
"$GODOT" --headless --path "$ROOT/shell" --import 2>&1 | tee "$ROOT/logs/import-shell.log" || true
echo "=== run 1: no pack ==="
"$GODOT" --headless --path "$ROOT/shell" -- --pck=user://definitely_missing.pck --s0-selftest 2>&1 | tee "$ROOT/logs/run-no-pck.log"
grep -q "S0_NO_PCK_UI_READY" "$ROOT/logs/run-no-pck.log"
echo "=== run 2: with test pack ==="
"$GODOT" --headless --path "$ROOT/shell" -- --pck="$ROOT/build/test.pck" --s0-selftest 2>&1 | tee "$ROOT/logs/run-with-pck.log"
grep -q "S0_LOAD_RESOURCE_PACK .* ok=true" "$ROOT/logs/run-with-pck.log"
grep -q "S0_TEST_SCENE_READY" "$ROOT/logs/run-with-pck.log"
grep -q "S0_BUTTON_COUNT=3" "$ROOT/logs/run-with-pck.log"
echo "S0_SELFCHECK_PASS"
