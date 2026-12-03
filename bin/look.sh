#!/usr/bin/env bash
# look.sh —— 自己看：定位窗口 → 激活 → 截图 → 打印 PNG 路径（可直接喂 read）。
# 实现全在本仓 tools/gui/（x11.lua + lib/liblite_capture.so，FFI 直调，零 import/xdotool/wmctrl）。
#
#   bin/look.sh                       # 列窗口清单
#   bin/look.sh --class love-11.5     # 按 WM_CLASS
#   bin/look.sh --name "iso battle"   # 按标题
#   bin/look.sh --pid 86055 | --active | --full
#   bin/look.sh --class x --width 900 --pick 2
#   LOOK_COPY=_look.png bin/look.sh --class x     # 顺手拷进工作区再 Read
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/gui/lua.sh"
exec "$LUAJIT_BIN" "$ROOT/tools/gui/look.lua" "$@"
