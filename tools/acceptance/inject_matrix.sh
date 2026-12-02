#!/bin/bash
# Runs the safe subset of the injection compatibility matrix and writes a report.
#
# - Chrome / VS Code run in throw-away user-data dirs (never touches your profile)
# - TextEdit is only touched when it is not already running
# - WeChat/Feishu/Slack/Notion/Xcode are intentionally NOT automated; run
#   `swift run vrmatrix --inject <bundleId>` manually with a draft window.
set -uo pipefail
WITH_VSCODE=0
[ "${1:-}" = "--with-vscode" ] && WITH_VSCODE=1
cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
VRM="$ROOT/mac/.build/debug/vrmatrix"
OUT="$ROOT/docs/verification"
STAMP="$(date +%Y%m%d-%H%M%S)"
REPORT="$OUT/inject-matrix-$STAMP.md"
TMP="$(mktemp -d /tmp/vr-matrix.XXXXXX)"
CHROME_PROFILE="$TMP/chrome"
VSCODE_DATA="$TMP/vscode"
VS_FILE="$TMP/vr-matrix-test.txt"

cleanup() {
  pkill -9 -f "user-data-dir=$CHROME_PROFILE" 2>/dev/null || true
  pkill -9 -f "user-data-dir=$VSCODE_DATA" 2>/dev/null || true
  rm -rf "$TMP" 2>/dev/null || true
}
trap cleanup EXIT

if [ ! -x "$VRM" ]; then
  echo "building vrmatrix…"
  (cd "$ROOT/mac" && swift build --product vrmatrix) || exit 2
fi

mkdir -p "$OUT"
printf 'VoiceRelay matrix test\n' > "$VS_FILE"

declare -a NAMES=() STATUS=() INJ_PATH=() MS=() REASON=()

run_case() {
  local name="$1"
  local bundle="$2"
  local json="$TMP/$name.json"
  local err="$TMP/$name.err"
  echo "== $name ($bundle)"
  if "$VRM" --json --inject "$bundle" --text "VoiceRelay 矩阵测试 $name 123" >"$json" 2>"$err"; then
    local path ms
    path=$(python3 -c "import json,sys;d=json.load(open('$json'));print(d.get('path',''))" 2>/dev/null || echo "?")
    ms=$(python3 -c "import json;d=json.load(open('$json'));print(d.get('inject_ms',''))" 2>/dev/null || echo "?")
    NAMES+=("$name"); STATUS+=("ok"); INJ_PATH+=("$path"); MS+=("$ms"); REASON+=("")
  else
    local reason
    reason=$(head -1 "$err" 2>/dev/null)
    if [ -z "$reason" ]; then
      reason=$(python3 -c "import json;d=json.load(open('$json'));print(d.get('reason',''))" 2>/dev/null || echo "failed")
    fi
    NAMES+=("$name"); STATUS+=("FAIL"); INJ_PATH+=("-"); MS+=("-"); REASON+=("$reason")
  fi
}

# Chrome — isolated profile, local data: textarea
if [ -d "/Applications/Google Chrome.app" ]; then
  open -na "Google Chrome" --args --user-data-dir="$CHROME_PROFILE" --no-first-run \
    --new-window 'data:text/html,<html><body><textarea autofocus style="width:600px;height:220px;font-size:20px"></textarea></body></html>'
  sleep 3
  run_case chrome com.google.Chrome
else
  NAMES+=("chrome"); STATUS+=("skipped"); INJ_PATH+=("-"); MS+=("-"); REASON+=("not installed")
fi

# VS Code — fresh isolated profiles need a human click into the editor before
# Monaco exposes a focusable input, so this is manual by default.
if [ -d "/Applications/Visual Studio Code.app" ]; then
  if [ "$WITH_VSCODE" = "1" ]; then
    ("/Applications/Visual Studio Code.app/Contents/MacOS/Electron" \
      --user-data-dir="$VSCODE_DATA" --disable-workspace-trust --new-window "$VS_FILE" >/dev/null 2>&1 &)
    sleep 10
    run_case vscode com.microsoft.VSCode
  else
    NAMES+=("vscode"); STATUS+=("manual"); INJ_PATH+=("-"); MS+=("-")
    REASON+=("focus the editor, then run: swift run vrmatrix --inject com.microsoft.VSCode")
  fi
else
  NAMES+=("vscode"); STATUS+=("skipped"); INJ_PATH+=("-"); MS+=("-"); REASON+=("not installed")
fi

# TextEdit — only when it is not already running (never touch user documents)
if pgrep -x TextEdit >/dev/null; then
  NAMES+=("textedit"); STATUS+=("skipped"); INJ_PATH+=("-"); MS+=("-"); REASON+=("already running")
else
  open -a TextEdit
  sleep 2
  run_case textedit com.apple.TextEdit
  osascript -e 'tell application "TextEdit" to quit saving no' >/dev/null 2>&1 || true
fi

# Summary report
fail=0
report_body() {
  echo "# 注入矩阵报告 · $STAMP"
  echo
  echo "| App | 状态 | 路径 | 耗时 | 备注 |"
  echo "|---|---|---|---|---|"
  for i in "${!NAMES[@]}"; do
    echo "| ${NAMES[$i]} | ${STATUS[$i]} | ${INJ_PATH[$i]} | ${MS[$i]} | ${REASON[$i]} |"
  done
  echo
  echo "非自动化目标（微信/飞书/Slack/Notion/Xcode）：请手动运行 \`swift run vrmatrix --inject <bundleId>\`，微信/飞书先用草稿框。"
}
report_body > "$REPORT"
for st in "${STATUS[@]}"; do [ "$st" = "FAIL" ] && fail=1; done
cat "$REPORT"

echo
echo "report: $REPORT"
exit $fail