# tools/gui —— 屏幕层：看 + 点（纯 FFI，零子进程）

从 lite 拷来后**本仓独立发展**，不依赖 lite 的安装路径，也不再调 `import` / `xdotool` / `wmctrl`。

| 文件 | 作用 |
|---|---|
| `x11.lua` | 窗口枚举 / 精确定位（class·name·pid·active）/ 激活 / 截图 |
| `xdo.lua` | libxdo.so.3 + libXtst：点击 / 按键 / 输入 / is_top / covered_ratio |
| `lib/liblite_capture.so` | XGetImage → PNG（无外部命令） |
| `scale.lua` | cairo FFI 缩放，给"看图"省 token |
| `look.lua` / `poke.lua` | 上面两个命令的实现 |

```bash
bin/look.sh --list                            # 窗口一览
bin/look.sh --class love-11.5                 # 定位→激活→截图→缩到 1280
LOOK_COPY=_look.png bin/look.sh --class x     # 顺手拷进工作区再 Read
bin/poke.sh info  love-11.5                   # 几何 + is_top + covered
bin/poke.sh click love-11.5 300 500
bin/poke.sh key   love-11.5 space
bin/poke.sh type  love-11.5 "hello"
```

环境变量：`LUAJIT=` 指定解释器（默认顺序 系统 luajit → `$ISO_LUAJIT` → lite 自带 → godot host）；
`ISO_SHOT_DIR=` 截图目录（默认 `$TMPDIR/iso-shot`）；`ISO_CAPTURE_LIB=` 指定 .so。

**为什么拷进来**：以前 `bin/look.sh`/`bin/poke.sh` 只是个壳，实现全在 `~/.local/share/lite/`，
引擎/工具演进会互相牵制。现在实现在仓库里，出了 bug 直接改、直接提交，也能给别人跑。
