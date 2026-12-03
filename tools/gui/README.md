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

**为什么拷进来 / 以后怎么维护**：以前 `bin/look.sh`/`bin/poke.sh` 只是个壳，实现全在
`~/.local/share/lite/`，出了 bug 只能隔着一层改别人的安装目录。现在实现在仓库里。

> 上游（lite 的 `ffi/x11.lua`、`ffi/xdo.lua`）**基本不再更新**，所以这份是**一次性快照，本仓自己拥有**：
> 不再对齐上游、不加同步脚本、不设 submodule，改坏了就在这里改。也正因为如此，
> **只认仓库这份 `.so`**（`ISO_CAPTURE_LIB` 可显式覆盖），不再把 lite 的安装路径列进候选——
> 那是另一份可能更旧的库，静默命中会让人以为改的是本仓代码。

## 顺手修的坑

- **`ipairs` + nil 占位**：原来写 `{os.getenv("X"), here.."/lib/…", …}`，环境变量没设时首元素为 `nil`
  → `ipairs` 在 index 1 立刻返回 → 整个候选表等于空，报 `liblite_capture.so not found`。
  现在用 `add()` 只追加真值。（这个 bug 在"必须先设某个环境变量"时才不出现，很难发现。）
- **截图默认目录**：`LITE_SHOT_DIR` 未设时会拼成相对路径 `lite-shot/screen.png`（依赖 cwd）→
  改为 `ISO_SHOT_DIR`，默认 `$TMPDIR/iso-shot`，绝对路径。
- **`bin/poke.sh info` 的 geom 全是 0**：libxdo 对没有 `WM_NORMAL_HINTS` 的窗口给 0。
  几何一律看 `bin/look.sh` 的 `locate: … geom=WxH` 行；poke 的 `is_top/covered` 仍然准。
