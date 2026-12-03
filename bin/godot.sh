#!/usr/bin/env bash
# godot.sh —— Godot 版游戏的无头工具入口（纯 LuaJIT FFI 驱动 libgodot，无 GDScript）
# @usage bin/godot.sh run                    窗口跑（= game/godot/run.sh）
#        bin/godot.sh shot <out.png> [帧数]   跑 N 帧后抓一张（默认 120）
#        bin/godot.sh capture <dir> [AUTO]    无人值守连拍（AUTO=ult|whirl）
#        bin/godot.sh gif <dir> <out.gif> [fps]   逐帧 → GIF（StaticPy）
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
run="$root/game/godot/run.sh"
cmd="${1:-run}"; shift || true
case "$cmd" in
  run) exec "$run" ;;
  shot)
    out="${1:-$HOME/iso_gen/godot_shot.png}"; frames="${2:-120}"
    OUT="$out" FRAMES="$frames" "$run" >/dev/null 2>&1 || true
    [ -s "$out" ] || { echo "抓图失败：$out" >&2; exit 1; }
    echo "$out" ;;
  capture)
    dir="${1:-$HOME/iso_gen/godot_cap}"; auto="${2:-ult}"
    AUTO="$auto" CAPTURE_DIR="$dir" "$run" >/dev/null 2>&1 || true
    n=$(ls "$dir"/*.png 2>/dev/null | wc -l)
    echo "$dir  ($n 帧)"
    "$root/bin/motion.sh" "$dir" '*.png' 2>/dev/null | tail -3 || true ;;
  gif)
    dir="$1"; out="$2"; fps="${3:-20}"
    /opt/StaticPy/anim/frames_to_gif "$dir"/*.png "$out" --fps "$fps" 2>/dev/null \
      || { echo "需要 /opt/StaticPy/anim/frames_to_gif" >&2; exit 1; }
    echo "$out" ;;
  *) echo "用法: bin/godot.sh {run|shot|capture|gif} …" >&2; exit 2 ;;
esac
