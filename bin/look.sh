#!/usr/bin/env bash
# look.sh —— 「自己看」：定位窗口 → 激活 → 截图，只走 lite 自带（liblite_capture + libxdo），
#            不依赖 import / wmctrl / xdotool 子进程。
# @usage bin/look.sh                         # 列所有窗口（id/name/class/pid/可见/层序）
#        bin/look.sh --class love-11.5       # 按 WM_CLASS 定位后截图
#        bin/look.sh --name "iso battle"     # 按标题
#        bin/look.sh --active                # 当前活动窗口
#        bin/look.sh --full                  # 全屏（不定位）
# @env   LOOK_COPY=<path>  把图复制到该路径（read 工具只能读工作区内，agent 循环用）
#        最后一行永远输出 PNG 绝对路径
set -euo pipefail
LITE="${LITE_ROOT:-$HOME/.local/share/lite}"
[ -x "$LITE/tools/lite-lua" ] || { echo "缺 lite 自带工具：$LITE/tools/lite-lua" >&2; exit 1; }
out="$(DISPLAY="${DISPLAY:-:0}" "$LITE/tools/lite-lua" "$LITE/tools/see.lua" "$@" 2>&1 | tee /dev/stderr | tail -1)"
case "$out" in /*.png) ;; *) echo "截图失败" >&2; exit 1 ;; esac
[ -n "${LOOK_COPY:-}" ] && cp -f "$out" "$LOOK_COPY"
echo "$out"
