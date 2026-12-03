# Godot 版：纯 LuaJIT FFI 驱动 libgodot（无 GDScript / 无中间层）

同一款游戏在 LÖVE 与 Godot 上是**两套独立代码**（见 AGENTS.md：不做共享抽象）。
Godot 这套的玩法逻辑、渲染、输入、抓帧**全是 Lua**，通过 LuaJIT FFI 直接调
`libgodot.linuxbsd.template_release.x86_64.so` 的 C 接口，跑在自建的嵌入循环里。

> 为什么不是 GDScript / GDExtension：agent 要能**改一行、看一帧**。
> 全 Lua ⇒ 没有编译期、没有桥进程、没有两套语言的状态同步，改完立刻能截到图。

## 1. 文件

| 路径 | 作用 |
|---|---|
| `game/godot/godot.lua` | 驱动层（472 行）：`boot/run/capture/shutdown` + 绘制原语 + 输入 + 保活 |
| `game/godot/main.lua` | 游戏本体：Sim 装配 + 渲染 + juice + 输入 + AUTO 连拍 |
| `game/godot/selftest.lua` | 原语自检（矩形/线/圆/弧/菱形/贴图/中文） |
| `game/godot/apicheck.lua` | **API 门禁**：扫源码里的 `Class.method` → 问 `ClassDB` 存在性 → 输入/绘制原语实调（抓「没走到的分支里写错 API」） |
| `game/godot/run.sh` | 启动器（设 `LIBGODOT`；无头模式自动走 `xvfb-run` + 校验 pck） |
| `game/godot/project/` | 最小 `project.godot` + `main.tscn`（打成 `luajit.pck` 放宿主旁） |
| `game/godot/tools/mkpck.lua` | 造 pck（模板构建禁用 `--path`，只能靠宿主进程名找 pck） |
| `bin/godot.sh` | 仓库入口：`run / shot / capture / gif` |
| `bin/dev.sh game/godot` | 热重载：改 `.lua` 存盘即重启 |

## 2. 环境准备：依赖 + 源码编译

### 2.1 依赖库（Ubuntu 24.04 实测）

```bash
sudo apt-get install -y \
  build-essential pkg-config python3 python3-venv \
  libx11-dev libxcursor-dev libxinerama-dev libxrandr-dev libxi-dev \
  libgl1-mesa-dev libglu1-mesa-dev \
  libwayland-dev \
  libasound2-dev libpulse-dev \
  libudev-dev libdbus-1-dev libfontconfig1-dev
```

| 组 | 包 | 对应 |
|---|---|---|
| 编译 | `build-essential`（gcc 13.3）、`pkg-config`、`python3` | scons 的 C/C++ 工具链 |
| 窗口 | `libx11-dev libxcursor-dev libxinerama-dev libxrandr-dev libxi-dev` | `platform/linuxbsd` 的 X11 后端 |
| GPU | `libgl1-mesa-dev libglu1-mesa-dev` | OpenGL 3.3 |
| Wayland | `libwayland-dev`（含 `wayland-scanner`） | 缺则自动关掉 Wayland，只留 X11 |
| 音频 | `libasound2-dev libpulse-dev` | ALSA / PulseAudio |
| 系统 | `libudev-dev libdbus-1-dev libfontconfig1-dev` | 输入设备 / 屏保抑制 / 系统字体 |

**不需要**装 freetype、harfbuzz、icu4c、libpng、zlib/zstd、brotli、webp、ogg/vorbis/theora、
mbedtls、pcre2、enet、miniupnpc、openxr、recastnavigation —— Godot 默认
`builtin_*=yes`，自带 thirdparty 源码一起编（`platform/linuxbsd/detect.py` 只在
`builtin_*=no` 时才去 `pkg-config`）。想省编译时间再考虑 `builtin_*=no` + 系统 `-dev`，
但 `icu4c` / `harfbuzz` 走系统库对 GDExtension 有已知问题。

### 2.2 scons（PEP-668 装不进系统）

Ubuntu 24.04 的 python 是 externally-managed，`pip install scons` 会被拒：

```bash
python3 -m venv ~/iso_gen/godot/.venv
~/iso_gen/godot/.venv/bin/pip install scons      # 实测 SCons 4.11.1
```

### 2.3 拿源码 + 编 shared library

```bash
cd ~/iso_gen/godot
curl -LO https://github.com/godotengine/godot/releases/download/4.7.2-stable/godot-4.7.2-stable.tar.gz
tar xf godot-4.7.2-stable.tar.gz && cd godot-4.7.2-stable

~/iso_gen/godot/.venv/bin/scons \
  platform=linuxbsd target=template_release arch=x86_64 \
  library_type=shared_library -j6
```

- 产物：`bin/libgodot.linuxbsd.template_release.x86_64.so`（**108 MB**）
- 实测 6 核 **00:10:51**，0 error；源码树 1.0 GB
- **4.7 起 `library=yes` 已废弃**，必须是 `library_type=shared_library`；
  用旧参数会得到可执行文件，**不会导出嵌入用的 C 接口**
- 官方发行版二进制（`Godot_v4.7.2-stable_linux.x86_64`）同理：只能跑工程，**不能当库用**
- **本地不留编辑器二进制**：`project/` 里只有一个空 `Node`（`main.tscn` 51 字节），
  逻辑全在 Lua，编辑器打开也看不到一行代码、更跑不起游戏 → 146 MB 白占，已删；
  真要开再下（仅 `.tscn` 手工校验才用得上）

编译产物要导出的入口（x86_64 mangled）：

```
libgodot_create_godot_instance(GDExtensionInt argc, char **argv, init_cb)
libgodot_destroy_godot_instance(GodotInstance *)
_ZN13GodotInstance5startEv
_ZN13GodotInstance9iterationEv
```

## 3. 宿主 luajit + pck（模板构建的硬约束）

`template_release` 构建**禁用 `--path` / `--main-pack`**，只按「宿主可执行文件同目录的
`<宿主名>.pck`」找工程数据（`project_settings.cpp:720-743`，不受 `OVERRIDE` 影响）。
所以宿主是**一份复制出来的 luajit**，pck 必须与它同名同目录：

```bash
cp ~/.local/share/lite/third_party/luajit/src/luajit ~/iso_gen/godot/host/luajit  # 任意 luajit 均可

luajit game/godot/tools/mkpck.lua \
  ~/iso_gen/godot/host/luajit.pck game/godot/project project.godot main.tscn
# → pck V3（未加密），2 个文件，504 字节
```

pck 里缺 `project.godot` / `main.tscn`，或干脆没有 pck，引擎会弹**阻塞式 ALERT 框**
（`Couldn't load project data … Is the .pck file missing?`）——无人值守会永久挂住。
`run.sh` 启动前会校验 magic `GDPC` 与两个条目，缺了就自动调 `mkpck.lua` 重建。

## 4. FFI 集成：Lua 侧怎么调引擎

`game/godot/godot.lua` 是唯一驱动层，四块：

### 4.1 实例生命周期

```lua
local lib = ffi.load(os.getenv('LIBGODOT'))
-- libgodot_create_godot_instance(1, argv, init_cb) → GodotInstance*
-- 每帧：start() 一次 → 之后 iteration()；iteration() 返回 false = 继续
```

### 4.2 方法调用：MethodBind，不要猜 hash

- 具体类的方法：`ClassDB::get_method(class, name)` → MethodBind → `method_bind_call`；
- **反例（踩过）**：`classdb_get_method_bind` 要**精确兼容 hash**，它是
  `MethodInfo::get_compatibility_hash()`（murmur3-32，seed `0x7F07C65` + `hash_fmix32`）。
  Lua 侧复算会因 >2^53 丢精度算错 → 报
  `Method 'GodotInstance.start' has changed`。**不要在 Lua 里算 hash**。
- `GodotInstance::start/iteration` **没有 MethodBind** → 直接 dlsym 导出符号
  `_ZN13GodotInstance5startEv` / `_ZN13GodotInstance9iterationEv`。

### 4.3 绘制：整个屏幕是一段 Lua 的 `draw()`

用 `classdb_construct_object("Node2D")` 建画布，`add_child` 挂到 `root`，
把 Lua 函数包成 **Callable** 接到 `draw` 信号（`connect`）。于是美术 = 一段 Lua 函数。

| 原语 | 说明 |
|---|---|
| `rect / line / circle / arc / ellipse` | CanvasItem 画图，`filled` 切换实心/描边，`width` 线宽 |
| `quad(cx,cy,ax,ay,bx,by)` | 四点半轴表达（菱形 = 两组半轴） |
| `diamond(cx,cy,w,h)` | `quad(cx,cy,w/4,h/4,-w/4,h/4)`（基向量即半轴） |
| `image / image_ex` | 贴图（`image_ex` 带 rot/scale/origin/modulate） |
| `text / text_width` | 中文字体（仓耳今楷02） |
| `transform / reset_transform` | Transform2D：布局是 `float[6]` = x 轴 / y 轴 / 原点 |

### 4.4 可复现 + 保活

```lua
G.run(120, { dt = 1/60, each = function(i) ... G.capture(...) end })
G.keep(tex)     -- RefCounted（字体/贴图）下一帧会被释放 → 必须保活
```

- **固定步长**：`CAPTURE_DIR` / `OUT` 模式一律 `dt=1/60`，帧序列可逐字节复现；
  交互模式用真实 dt。
- `G.load_texture` 缺文件会打 Godot ERROR 噪声 → 先 `io.open` 探存在再加载。

## 5. 命令

```bash
bin/godot.sh run                      # 窗口跑（= game/godot/run.sh）
bin/dev.sh game/godot                 # 热重载（改 .lua 存盘即重启）
bin/godot.sh shot ~/iso_gen/x.png 120 # 跑 120 帧抓一张
bin/godot.sh capture ~/iso_gen/cap ult   # AUTO=ult|whirl 无人值守连拍 + 运动自检
bin/godot.sh gif ~/iso_gen/cap ~/iso_gen/cap.gif 20
```

**非交互保护**：`CAPTURE_DIR` / `OUT` 模式自动套 `xvfb-run` + `timeout ${GODOT_TIMEOUT:-180}`；
超时退出码 124 并提示「多半是引擎弹了阻塞式 ALERT」；缺 `libgodot.so` / 宿主 `luajit` /
pck 无效都在启动前 `exit 1` 并说明原因，不会静默挂死。

等价裸命令（排错用）：

```bash
LIBGODOT=~/iso_gen/godot/godot-4.7.2-stable/bin/libgodot.linuxbsd.template_release.x86_64.so \
  xvfb-run -a ~/iso_gen/godot/host/luajit game/godot/main.lua
```

## 6. 自检（证明集成没坏）

```bash
LIBGODOT=~/iso_gen/godot/godot-4.7.2-stable/bin/libgodot.linuxbsd.template_release.x86_64.so \
  xvfb-run -a ~/iso_gen/godot/host/luajit game/godot/selftest.lua
# → 48924 字节 PNG，中文 / 贴图 / 矩形 / 线 / 圆 / 弧 / 菱形 / 变换 全通过
```

改驱动层后**先跑这个**，再跑 `bin/godot.sh shot`；两层都过才是引擎侧没问题。

## 7. 关键约束（踩过的坑）

| 症状 | 原因 / 修法 |
|---|---|
| 阻塞式 ALERT，卡死不退 | 缺 pck / pck 里缺 `project.godot`+`main.tscn`；`run.sh` 自动校验重建 |
| `argv[0]` 给项目目录没用 | template 构建只认宿主旁的 `<名字>.pck`（`GD_PROJECT=<dir>` 也无效） |
| `Method 'GodotInstance.start' has changed` | 猜了 hash；改用 dlsym 的 mangled 符号 |
| `get_variant_to_type_constructor` 返回指针不可调用 | 先 cast 成函数类型 |
| 下一帧 `rp_font is null` | RefCounted 被释放；`G.keep(o)` 保活 |
| `Window.set_clear_color` 不存在 | 改用 `G.rect` 铺背景 |
| 无头下起不来 | 必须 `xvfb-run`（有 `DISPLAY` 才建窗口） |
| 空心/同名帧 md5 相同 | 帧没推进；确认 `iteration()` 的 **false = 继续** 语义 |

## 8. 与 LÖVE 版的差异

Sim 复用同一份 `iso_engine/lib/lua/game/`（纯 Lua，引擎无关）；差异只在
渲染 / 输入 / 抓帧与**画面取舍**：Godot 版是正交压扁俯视（格子画 `rect`，不是菱形
`quad`），垂直留 1.15 行给角色，HUD 有底板。两边各自演进，不追求逐像素一致。
