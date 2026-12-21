#!/usr/bin/env bash
# Export the self-made test project as build/test.pck
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"
mkdir -p "$ROOT/build" "$ROOT/logs"
"$GODOT" --headless --path "$ROOT/test-pck" --import 2>&1 | tee "$ROOT/logs/import-test-pck.log" || true
"$GODOT" --headless --path "$ROOT/test-pck" --export-pack "S0 Test PCK" "$ROOT/build/test.pck" 2>&1 | tee "$ROOT/logs/export-test-pck.log"
ls -lh "$ROOT/build/test.pck"
