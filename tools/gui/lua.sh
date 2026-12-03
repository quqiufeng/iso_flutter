# lua.sh —— 找 LuaJIT（被 bin/look.sh、bin/poke.sh source；也可 shell 里直接 source 用）。
# 顺序：$LUAJIT → 系统 luajit → 本仓 $ISO_LUAJIT → lite 自带（最后兜底，不强制依赖）
LUAJIT_BIN=${LUAJIT:-}
if [ -z "$LUAJIT_BIN" ]; then
  for c in "$(command -v luajit 2>/dev/null || true)" \
           "${ISO_LUAJIT:-}" \
           "$HOME/.local/share/lite/third_party/luajit/src/luajit" \
           "$HOME/iso_gen/godot/host/luajit"; do
    if [ -n "$c" ] && [ -x "$c" ]; then LUAJIT_BIN=$c; break; fi
  done
fi
if [ -z "${LUAJIT_BIN:-}" ]; then
  echo "找不到 luajit：装 lua5.1/luajit，或 LUAJIT=/path/to/luajit bin/look.sh ..." >&2
  return 1 2>/dev/null || exit 1
fi
