#!/usr/bin/env bash
# 跑 Godot 版游戏（纯 LuaJIT FFI 驱动 libgodot，无 GDScript）
#   game/godot/run.sh                       窗口跑
#   AUTO=ult CAPTURE_DIR=~/iso_gen/gd_ult game/godot/run.sh   无头连拍
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GDH="${GD_HOME:-$HOME/iso_gen/godot}"
LIBGODOT="${LIBGODOT:-$GDH/godot-4.7.2-stable/bin/libgodot.linuxbsd.template_release.x86_64.so}"
LJ="${LUAJIT:-$GDH/host/luajit}"   # host/luajit 旁边放 luajit.pck（模板构建按宿主进程名找 pck）
export LIBGODOT ISO_ROOT="$ROOT"

[ -e "$LIBGODOT" ] || { echo "[godot] 找不到 libgodot：$LIBGODOT" >&2; exit 1; }
[ -x "$LJ" ]       || { echo "[godot] 找不到宿主 luajit：$LJ" >&2; exit 1; }

# 模板构建禁 --path/--main-pack：pck 必须与宿主可执行文件同目录同名（按进程名查找）。
# 缺了就自动重建，否则引擎会弹 "Couldn't load project data ... Is the .pck file missing?"
PCK="$(dirname "$LJ")/$(basename "$LJ").pck"
pck_ok() {
  [ -s "$PCK" ] || return 1
  [ "$(head -c 4 "$PCK")" = "GDPC" ] || return 1
  grep -qa "project.godot" "$PCK" || return 1
  grep -qa "main.tscn" "$PCK" || return 1
}
if ! pck_ok; then
  echo "[godot] pck 缺失/损坏：$PCK → 从 game/godot/project 重建" >&2
  "$LJ" "$ROOT/game/godot/tools/mkpck.lua" "$PCK" "$ROOT/game/godot/project" \
        project.godot main.tscn >&2
  pck_ok || { echo "[godot] 重建后仍无效，放弃" >&2; exit 1; }
fi

cd "$ROOT"
# 非交互（CAPTURE_DIR/OUT）：走 xvfb + 超时，绝不卡在阻塞式 ALERT 框上等人点 OK
if [ -n "${CAPTURE_DIR:-}${OUT:-}" ]; then
  T="${GODOT_TIMEOUT:-180}"
  rc=0
  timeout -k 5 "$T" xvfb-run -a "$LJ" game/godot/main.lua "$@" || rc=$?
  if [ "$rc" = 124 ] || [ "$rc" = 137 ]; then
    echo "[godot] 超时 ${T}s 被杀：多半是引擎启动失败弹了阻塞式 ALERT（检查 pck / LIBGODOT）" >&2
    exit 124
  fi
  exit "$rc"
fi
exec "$LJ" game/godot/main.lua "$@"
