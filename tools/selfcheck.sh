#!/usr/bin/env bash
# S0 self-check: export test.pck, then run the shell headless twice:
#  1) without a pack  -> bundled builtin test scene, button count = 3
#  2) with test.pck   -> external pack wins, its test scene runs
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"
mkdir -p "$ROOT/logs"
bash "$ROOT/tools/build-test-pck.sh"
"$GODOT" --headless --path "$ROOT/shell" --import 2>&1 | tee "$ROOT/logs/import-shell.log" || true
echo "=== run 1: no pack (builtin test scene) ==="
"$GODOT" --headless --path "$ROOT/shell" -- --pck=user://definitely_missing.pck --s0-selftest 2>&1 | tee "$ROOT/logs/run-no-pck.log"
grep -q "S0_NO_PCK_BUILTIN_TEST" "$ROOT/logs/run-no-pck.log"
grep -q "S0_BUILTIN_TEST_SCENE_READY" "$ROOT/logs/run-no-pck.log"
grep -q "S0_BUTTON_COUNT=3" "$ROOT/logs/run-no-pck.log"
grep -q "S0_CJK_FONT_LOAD err=0" "$ROOT/logs/run-no-pck.log"
grep -qE "S4_README_(WRITTEN|EXISTS)" "$ROOT/logs/run-no-pck.log"
grep -q "S4_DIAG" "$ROOT/logs/run-no-pck.log"
echo "=== run 2: with test pack ==="
"$GODOT" --headless --path "$ROOT/shell" -- --pck="$ROOT/build/test.pck" --s0-selftest 2>&1 | tee "$ROOT/logs/run-with-pck.log"
grep -q "S0_LOAD_RESOURCE_PACK .* ok=true" "$ROOT/logs/run-with-pck.log"
grep -q "S0_TEST_SCENE_READY" "$ROOT/logs/run-with-pck.log"
grep -q "S0_BUTTON_COUNT=3" "$ROOT/logs/run-with-pck.log"
echo "=== run 2b: bad pack (failure shown, not silent) ==="
head -c 4096 /dev/urandom > "$ROOT/build/bad.pck"
"$GODOT" --headless --path "$ROOT/shell" -- --pck="$ROOT/build/bad.pck" --s0-selftest > "$ROOT/logs/run-bad-pck.log" 2>&1 || true
grep -q "S4_PACK_LOAD_FAILED" "$ROOT/logs/run-bad-pck.log"
grep -q "S4_DIAG" "$ROOT/logs/run-bad-pck.log"
! grep -q "S0_BUILTIN_TEST_SCENE_READY" "$ROOT/logs/run-bad-pck.log"
echo "=== run 3: fake game pack (project config: input/buses/settings) ==="
python3 "$ROOT/tools/make_fake_game_pck.py" "$ROOT/build/fake-game.pck"
# Isolated HOME so first-run settings seeding is exercised every time.
FAKE_HOME="$ROOT/build/selfcheck-home"
rm -rf "$FAKE_HOME"; mkdir -p "$FAKE_HOME"
HOME="$FAKE_HOME" "$GODOT" --headless --path "$ROOT/shell" -- --pck="$ROOT/build/fake-game.pck" --s0-selftest 2>&1 | tee "$ROOT/logs/run-fake-game.log"
grep -q "S3_PROJECT_CONFIG_APPLIED actions=9 buses=5 settings=seeded" "$ROOT/logs/run-fake-game.log"
grep -q "FAKE_MENU_READY buses=5 settings_ok=true" "$ROOT/logs/run-fake-game.log"
grep -q "S5_LOG" "$ROOT/logs/run-fake-game.log"
FAKE_LOG=$(find "$FAKE_HOME" -name "加载日志.txt" | head -1)
test -n "$FAKE_LOG" && grep -q "切到菜单场景" "$FAKE_LOG" && echo "load log file OK: $FAKE_LOG"
! grep -q "SCRIPT ERROR" "$ROOT/logs/run-fake-game.log"
if [ -f "$ROOT/game-source/converted/game.pck" ]; then
  echo "=== run 4: real converted pack (local only, if present) ==="
  REAL_HOME="$ROOT/build/selfcheck-home-real"
  rm -rf "$REAL_HOME"; mkdir -p "$REAL_HOME"
  timeout 60 env HOME="$REAL_HOME" "$GODOT" --headless --path "$ROOT/shell" -- --pck="$ROOT/game-source/converted/game.pck" 2>&1 | tee "$ROOT/logs/run-real-game.log" || true
  grep -q "S3_PROJECT_CONFIG_APPLIED" "$ROOT/logs/run-real-game.log"
  grep -q "user entered scene: menu" "$ROOT/logs/run-real-game.log"
  grep -q "S5_LOG.*线程加载完成" "$ROOT/logs/run-real-game.log"
  grep -qE "S6_IMPORT_FIX (fixed=[0-9]+ ok=true|cached ok=true|none)" "$ROOT/logs/run-real-game.log"
  grep -q "依赖检查完，失败 0 个" "$ROOT/logs/run-real-game.log"
  grep -qE "S7_TRANSLATIONS loaded=17 total=17" "$ROOT/logs/run-real-game.log"
  grep -q "S7_AUDIO buses=5 session=3" "$ROOT/logs/run-real-game.log"
  grep -q "S7_STRETCH size=(960, 540)" "$ROOT/logs/run-real-game.log"
  grep -q "S8_COLOR_PATCH" "$ROOT/logs/run-real-game.log"
  grep -q "S8_SCENE_CACHE" "$ROOT/logs/run-real-game.log"
  grep -qE "S9_OVERLAY script_patches=[0-9]+ ctex_aliases=[0-9]+" "$ROOT/logs/run-real-game.log"
  grep -q "S9_FULLRECT" "$ROOT/logs/run-real-game.log"
  REAL_LOG=$(find "$REAL_HOME" -name "加载日志.txt" | head -1)
  test -n "$REAL_LOG" && grep -q "GlobalSteam：_ready 跑完" "$REAL_LOG" && echo "real load log OK: $REAL_LOG"
  ! grep -q "SCRIPT ERROR" "$ROOT/logs/run-real-game.log"
  ! grep -q "out of bounds (buses" "$ROOT/logs/run-real-game.log"
fi
echo "S0_SELFCHECK_PASS"
