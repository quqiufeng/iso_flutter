#!/usr/bin/env bash
# poke.sh —— 自己点：判遮挡 → 激活 → 点击 / 按键 / 输入（libxdo.so.3 + libXtst，FFI 直调）。
#
#   bin/poke.sh list                     # 窗口一览（含 <-ACTIVE）
#   bin/poke.sh info  <class>            # 几何 + is_top + covered
#   bin/poke.sh click <class> X Y [btn]  # 窗口内相对坐标左键
#   bin/poke.sh key   <class> space      # space / r / Escape / ctrl+v
#   bin/poke.sh type  <class> "hello"
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/gui/lua.sh"
exec "$LUAJIT_BIN" "$ROOT/tools/gui/poke.lua" "$@"
