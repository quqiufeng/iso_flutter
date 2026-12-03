# AGENTS.md — 写图规范（写任何等距图 / 动画前**必读**）

> ## ⚠️ 铁律：生成图 / 动画，必须遵守 `docs/references/` 的最佳实践
> **任何一次生成图或动画前，必须先读、并严格遵守**：
> - **动画** → `docs/references/motion.md`（运动/交互最佳实践）—— **不遵守不算完成**；
> - 构图/明暗 → `docs/references/craft.md`；
> - 引擎用法 → `docs/references/kit.md`；
> - 自检 → `docs/references/verify.md`。
>
> 这些文档是"怎么画才好看 / 动画怎么做才对"的规范，**优先级高于个人直觉**。

> ## 📁 工作文件位置（铁律）
> **所有生成 / 中间 / 临时文件一律放 `~/iso_gen/`，禁止用 `/tmp`**（`/tmp` 会被清理，已经丢过文件）。
> 例：`~/iso_gen/<任务>/...`；最终产物再 `cp` 进仓库 `assets/`。

> ## 🎨 动态效果路线（铁律 · 顺序不能反）
> **凡"动态效果"（角色动作 / 打斗特效）：动画模型先定动作 → Nano 只负责高清重绘 → StaticPy 出游戏素材。**
> **不**手绑骨、**不**逐帧手绘、**不**直接拿单张图当动画、**不**先用 Nano 凭空摆姿势。
>
> ### ⭐ 第一步：动画模型出「动作正确但可能不清晰」的帧
> - 动作的唯一来源是动画模型（AnimateDiff + OpenPose ControlNet + 运动 LoRA，sd.cpp / static_comfyui）：
>   `bash /opt/static_comfyui/anim.sh "<prompt>" <outdir> <W> <H> <frames> <fps> <steps> <cfg> <seed>`
>   - 环境变量：`MOTION`（如 `mm_sd15_v3`）、`LORA`（运动 LoRA）、
>     `CONTROL_NET` + `CONTROL_DIR`（逐帧 OpenPose 骨架）、`POSE_FLIP`、`IPADAPTER*`；
>   - 本仓封装：`POSE_DIR=... POSE_FLIP=1 OUT=~/iso_gen/... ./dw_anim.sh`，产物 `anim.gif` + 逐帧 PNG；
> - 这一步只要求**动作/朝向/节奏/步幅正确**；不清晰、背景脏都可以接受，后面有 Nano 重绘。
>
> ### ⭐ 第二步：用动画帧的姿势 → Nano Banana 出高清姿势图
> - 把低清帧按**行优先**拼成 4×4 接触表（StaticPy `pack_sprites`），把它作为 `--ref`：
>   `bin/img_nano.sh "<prompt: 保持 4×4 同样 16 个姿势，只提升清晰度/细节>" \
>     --ref ~/iso_gen/sprite_ref_big.png --size 1:1 --res 4K --out ~/iso_gen/nano_sprite`
>   （模型 `gemini-nano-banana-2.1`，走 apimart.ai；密钥 `~/.env: APIMART_API_KEY`）
> - **`--ref` 必须是该动作的真实姿势表**（不是另一张无关角色图）；**一次重绘整张 4×4 精灵图**，
>   16 个姿势在同一张图里 → 角色身份天然锁死；**不要逐帧单独重绘**（必漂）。
>
> ### ⭐ 第三步：StaticPy 后处理成游戏资源
> - `cutout` → `split_grid`（行优先）→ `align_head`（头盔 x / 脚底 y）→
>   `pack_sprites`（atlas + manifest，`FLIP=1` 出左向）→ `flatten` + `frames_to_gif`（预览）；
> - **Qwen-Image Edit**（`bin/img_qwen.sh`）只用于本地改图 / 补帧 / 修细节，**不能替代动画模型定动作**；
> - ComfyUI blueprints（按需）：`Image to Video (LTX-2.5 / Wan 2.2)`、
>   `First & Last Frame to Video (LTX-2.5 / FLF2V Wan VACE)`、`Frame Interpolation`、
>   `Motion Transfer (Wan Animate 2)`；
> - 顺序固定：**动画模型出动作帧 → 4×4 接触表 → Nano 高清重绘 → 抠图/对齐/atlas/GIF**。
>
> ### ⭐ 静态图（角色母图 / 封面 / 关键美术）
> - 仍优先 **Nano Banana**，必须传 `--ref` 并全程用同一张参考图；
> - 母图可用于锁角色形象（配合 IP-Adapter / 角色 LoRA），但**动作/帧序列不能由它代替动画模型**。

> ## 🧩 素材后处理（铁律）
> 切格 / 对齐 / atlas / manifest / GIF / 左右翻转 / 放大一律用 **StaticPy ELF**：
> `/opt/StaticPy/cutout`、`/opt/StaticPy/anim/{pack_sprites,frames_to_gif}`、`bin/{split_grid,align_head,flip,flatten,upscale}`。
> `bin/upscale 4x` 走 **Real-ESRGAN 模型**（`/data/models/image/realesr-general-x4v3.onnx`）；`2x` 才是像素画 Scale2x。
> **禁止**再用 PIL / numpy / ImageMagick / ffmpeg 做这些步骤。

## 1. 先读规范（`docs/references/`）

| 文档 | 内容 | 必读 |
|---|---|---|
| `docs/references/craft.md` | 构图 / 明暗 / 零件库 —— **怎么画才好看** | ★ 最重要 |
| `docs/references/kit.md` | 引擎 API（`iso`/`extrude`/`slabOf`/`cylinder`/`lathe`/`sphereOf`/`tubePieces`…） | ★ |
| `docs/references/motion.md` | 运动 / 交互 —— **动画最佳实践**（缓动 / 弹簧 / 一次性事件） | ★ |
| `docs/references/verify.md` | 自检 / 验证 | ★ |
| `docs/references/{3d,webgl,react,publish,walkthrough}.md` | 原项目文档（浏览器 / React / 画廊），按需参考 | — |

> `kit.md` 写的是原 JS API；**Dart / Lua 版 API 同名**（见 `iso_engine/lib/`）。

## 2. 写图步骤

1. **图定义**（用引擎摆零件 + 做动画）：
   - **Lua**：`app/lib/lua/figures/<name>.lua` —— `return function(lift, time) -> 绘制指令 JSON`；
   - **Dart**：`app/lib/main.dart` 写 `xxxFigure(canvas, palette, lift, time)`。
2. **注册**：在 `app/lib/main.dart` 的 `_figures` 加 `'<name>': Figure(...)`。
3. **构建**：`cd app && flutter build linux --release`。
4. **出图 / 出动画**：`bin/iso.sh render <name>` / `bin/iso.sh anim <name> --motion`。
5. **对照**：参考 `example/tmall-genie/`（同一张图的 **Lua + Dart 两版**，逐像素一致）。

## 3. 原则（摘自 craft）

- **单色线稿**（不是写实）：实体填充=**卡片底色**、可见面=**4 档近底色阴影**、边缘=**细线**（`hi/mid/lo/faint` 色阶）、`halo`=一层 blur 软投影。**light 主题**（白机身/浅底/深灰细边）才是"产品图"那版。
- **painter's order**：`depthOf = 点·视线`，从远到近画；**运动件每帧重排**。
- 图只管"**摆零件 + 动画**"，风格交给渲染层（`drawSolid`/`drawLine`/`drawDots`/`drawTube`）。

## 4. 引擎 / 架构

见仓库根 `README.md`（架构、技术栈、原理、双引擎、流水线）。

## 4.5 双引擎：LÖVE 与 Godot 各一套代码（不做中间层）

同一个游戏两个引擎 = **两套独立实现**，各自演进，不共享抽象层。Godot 版玩法/渲染/输入/抓帧**全是纯 Lua**
（LuaJIT FFI 直调 libgodot，不写 GDScript），细节见 `docs/godot.md`。

```bash
bin/dev.sh game/godot                    # Godot 版热重载（改 .lua 存盘即重启）
bin/godot.sh run                         # 窗口跑
bin/godot.sh shot ~/iso_gen/x.png 120    # 跑 N 帧抓一张
bin/godot.sh capture ~/iso_gen/cap ult   # AUTO=ult|whirl 连拍 + 运动自检（同 LÖVE）
bin/godot.sh gif ~/iso_gen/cap ~/iso_gen/cap.gif 20
```

- Sim 仍复用 `iso_engine/lib/lua/game/`（纯 Lua、引擎无关）；
- `bin/motion.sh`、录屏等**只吃 PNG** 的工具仓库级共享；
- 抓帧可复现：`CAPTURE_DIR`/`OUT` 时走固定步长 `dt=1/60`。

## 5. 蓝图：AI 游戏开发系统

把引擎封装成"AI 可驱动"的游戏运行时（Sim 纯 Lua / **Render LÖVE 或 Godot** + headless 步进 + 输入注入/回放 + 状态内省），
接上 agent 闭环 → **人类给想法与意见，AI 自己开发/试玩/看画面/迭代**。见 `docs/ai-game-system.md`；闭环方法论见 `docs/automation.md`。

## 6. 自驱视觉闭环：**截图 → 识别 → 调整**（agent 自己跑、自己看、自己改）

> 这就是 `docs/ai-game-system.md` 的"感知—推理—行动"落地：**不用人截图**，agent 自己抓窗口、看画面、改代码、再截。

```bash
# ① 跑（游戏窗口；或 ISO_EXPORT=<图名> 走离屏出图，无需窗口）
DISPLAY=:0 ISO_GAME=1 ~/iso_flutter/app/build/linux/x64/release/bundle/iso_app &

# ② 看：bin/look.sh = 定位 → 激活 → 截图（lite 自带 liblite_capture + libxdo，无子进程）
bin/look.sh --class iso_demo --width 1280        # 按 WM_CLASS（Flutter= com.example.iso_demo）
bin/look.sh --name "iso battle"                  # 按标题；--active / --full 也支持
bin/poke.sh list                                 # 窗口一览：id/name/class/pid/可见/层序/活动

# ③ 点：bin/poke.sh = 判遮挡 → 激活 → 点击 / 按键 / 输入（同样只用 lite 自带 ffi.xdo）
bin/poke.sh info  love-11.5                      # 几何 + is_top + covered 比例
bin/poke.sh click love-11.5 300 500              # 窗口内相对坐标左键
bin/poke.sh key   love-11.5 space                # 键名同 xdo：space / r / Escape / ctrl+v
bin/poke.sh type  love-11.5 "hello"

# ④ 看：LOOK_COPY=_look.png bin/look.sh ... → 再 Read _look.png（read 只能读工作区内）
# ⑤ 调：改代码 → 回 ① 再截
```

> **禁止再自己写截图/点击**：不 `import`、不 `xdotool`、不 `wmctrl`。
> 一律 `bin/look.sh`（看）+ `bin/poke.sh`（点），底层是 lite 自带的
> `lua/ffi/x11.lua`（libX11 + `liblite_capture.so`）与 `lua/ffi/xdo.lua`（libxdo.so.3 + libXtst）：
> 先按 class/pid/name **唯一定位**、查 `covered_ratio/is_top` **判遮挡**、自己发
> `_NET_ACTIVE_WINDOW` **激活**，全程零 fork。只有自带库真缺能力时才 FFI 补。

**要点**
- HUD 里有 **fps**（评估渲染开销）；`P` 暂停 NPC、`WASD` 走、`空格` pick、`R` 重开。
- **纯 Lua 玩法**用 `luajit` 驱动即可，**不需要窗口**（更快）：
  `luajit iso_engine/lib/lua/game/run.lua --script "goto:14,14;pick" --json --replay`
- 循环 = **写(码) → build → 跑 → 截图 → 看图 → 改**；人只给"想法/意见"。

## 7. 开发提速：热重载 + 抓图/录像 + 动效自检

> ### ⭐ 默认动作（改任何游戏 / 动效都按这个来，**不做=未完成**）
> 1. **用热重载跑**：`bin/dev.sh <game>` —— 改 `.lua` 存盘即自动重开，**不要手动 kill + 重启**；
> 2. **每次改动后「抓/录 + 自检」**：
>    - 抓帧：`AUTO=… CAPTURE_DIR=… love <game>`（动画触发时连拍）；
>    - 或录屏：`ffmpeg x11grab` 录窗口 → mp4；
>    - **自检**：`bin/motion.sh <帧目录>` → 看运动曲线，**确认真在动**（有峰值、非空帧、非卡死）；
> 3. 产物统一放 `~/iso_gen/`（**禁 `/tmp`**），需要给人看的再 `cp` 一份到 `~`。

### 用法
| 命令 | 作用 |
|---|---|
| `bin/dev.sh [game/love\|game/tetris]` | **热重载**：监控 `*.lua`，存盘即自动重开窗口（日志 `~/iso_gen/dev.log`）|
| `AUTO=ult\|whirl CAPTURE_DIR=DIR love game/love` | 无人值守：自动布兵放招并**触发时连拍** N 帧（`CAPTURE_FRAMES`，默认 40）|
| `AUTO=1 CAPTURE_DIR=DIR love game/tetris` | AI 自动玩，**消行时连拍** |
| 游戏内 `F2` | 手动开始连拍 |
| `bin/motion.sh <帧目录> [glob]` | **动效自检**：相邻帧 RMSE 运动曲线（峰值帧/近似静止/强度）|
| `bin/test.sh [sim\|love\|godot\|--update]` | **一键门禁**：Sim 用例 40 + 双引擎抓图/动效/状态不变式 + golden 像素 + **Godot API 存在性** + **日志零脚本错误**，**改完必跑**（~25s，退出码 0/1）；详见 `docs/TESTING.md` §8 |
| `ffmpeg -f x11grab -video_size WxH -framerate 30 -i :0.0+X,Y -t 秒 …` | 录窗口（`xdotool getwindowgeometry --shell $WID` 取 X/Y/W/H）|

```bash
# ① 改代码即时看（热重载）
bin/dev.sh game/tetris

# ② 抓「大招」全过程并自检
AUTO=ult CAPTURE_DIR=$HOME/iso_gen/ult CAPTURE_FRAMES=55 love game/love
bin/motion.sh ~/iso_gen/ult 'ult_*.png'      # → 帧数/平均变化/峰值帧/运动曲线

# ③ 录屏（更顺，动效完整）
DISPLAY=:0 AUTO=ult love game/love & sleep 1.2
WID=$(xdotool search --class love | head -1); eval "$(xdotool getwindowgeometry --shell $WID)"
ffmpeg -f x11grab -video_size ${WIDTH}x${HEIGHT} -framerate 30 -i :0.0+${X},${Y} -t 3.4 -pix_fmt yuv420p ~/iso_gen/ult.mp4
```

