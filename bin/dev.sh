#!/usr/bin/env bash
# dev.sh —— 热重载：监控游戏目录下 *.lua，存盘即自动重启（砍掉手动重启等待）
# @usage bin/dev.sh [game/love|game/godot|game/tetris]   # 默认 game/love
# @rule  只监听 .lua；改动保存后 ~0.6s 内重开窗口
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
game="${1:-game/love}"
dir="$root/$game"
[ -d "$dir" ] || { echo "找不到 $dir" >&2; exit 1; }
export DISPLAY="${DISPLAY:-:0}"

snap() { find "$dir" "$root/iso_engine/lib/lua/game" -type f -name '*.lua' -printf '%T@ %p\n' 2>/dev/null | sort; }

pid=""
case "$game" in
  game/godot*) start() { "$root/game/godot/run.sh" >"$HOME/iso_gen/dev.log" 2>&1 & pid=$!; } ;;
  *)           start() { love "$root/$game" >"$HOME/iso_gen/dev.log" 2>&1 & pid=$!; } ;;
esac
trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null || true' EXIT INT TERM

mkdir -p "$HOME/iso_gen"
last="$(snap)"
start
echo "[dev] 运行 $game（改 .lua 存盘即重载）"
while true; do
  sleep 0.6
  now="$(snap)"
  if [ "$now" != "$last" ]; then
    last="$now"
    echo "[dev] 检测到改动 → 重启"
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    sleep 0.15
    start
  fi
  kill -0 "$pid" 2>/dev/null || { echo "[dev] 进程已退出，等待改动后重启"; while [ "$(snap)" = "$last" ]; do sleep 0.6; done; last="$(snap)"; start; }
done
