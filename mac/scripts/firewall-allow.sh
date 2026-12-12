#!/bin/bash
# Adds ONLY an inbound exception for VoiceRelay.app.
# Requires an administrator because macOS firewall changes are privileged.
# This script never disables the firewall, SIP or Gatekeeper.
set -euo pipefail

APP="${1:-/Applications/VoiceRelay.app}"
FW="/usr/libexec/ApplicationFirewall/socketfilterfw"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "需要管理员权限：sudo $0 ${APP}" >&2
  exit 1
fi

if [[ ! -d "$APP" ]]; then
  echo "找不到 App：$APP" >&2
  exit 2
fi

STATE="$("$FW" --getglobalstate)"
if [[ "$STATE" != *"enabled"* ]]; then
  echo "防火墙当前不是开启状态，拒绝继续：$STATE" >&2
  echo "本脚本不会自动开启/关闭全局防火墙，请先人工确认系统设置。" >&2
  exit 3
fi

"$FW" --add "$APP"
"$FW" --unblockapp "$APP"
"$FW" --getappblocked "$APP"
"$FW" --getglobalstate
echo "完成：仅为 $APP 添加了入站例外；全局防火墙仍保持开启。"