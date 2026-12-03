#!/usr/bin/env bash
# poke.sh —— 「自己点」：用 lite 自带的 ffi.xdo（libxdo + Xtst）定位 / 判遮挡 / 激活 /
#            点击 / 按键 / 输入文本，全程无 xdotool 子进程。
# @usage bin/poke.sh info  <class>               # 窗口 id/几何/是否置顶/被遮挡比例
#        bin/poke.sh click <class> <x> <y> [btn] # 窗口内相对坐标点一下（默认左键）
#        bin/poke.sh key   <class> <seq>         # 如 space / r / Escape / ctrl+v
#        bin/poke.sh type  <class> <text>
#        bin/poke.sh list                        # 全部窗口一览
set -euo pipefail
LITE="${LITE_ROOT:-$HOME/.local/share/lite}"
[ -x "$LITE/tools/lite-lua" ] || { echo "缺 lite 自带工具：$LITE/tools/lite-lua" >&2; exit 1; }
exec env DISPLAY="${DISPLAY:-:0}" LITE_LUA="$LITE/lua" \
  "$LITE/tools/lite-lua" "$(dirname "$0")/poke.lua" "$@"
