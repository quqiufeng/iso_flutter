# 测试与回归（TESTING.md）

> 本仓（`iso_flutter`）能力的回归清单。每次改动后按此做回归。
> 画图/动画规范见 `AGENTS.md` 与 `docs/references/`。

## 0. 前提
```bash
export PATH="$HOME/development/flutter/bin:$PATH"
# 需要：ffmpeg、love 11.x、luajit、python3（StaticPy imgproc 用于骨架/镜像）
```
> 生成/中间文件一律放 `~/iso_gen/`（禁 `/tmp`）。

---

## 1. 引擎（Dart/Lua 等价 + 出图/出动画）
| # | 项目 | 命令 | 预期 |
|---|---|---|---|
| E1 | 双引擎对拍 | `iso_engine/tool/parity.sh` | 同图两版几何一致，渲染 RMSE≈1e-5 |
| E2 | 出静态图 | `bin/iso.sh render tmall-genie` / `... tmall-genie-dart` | 两版 PNG 逐像素一致 |
| E3 | 出动画 | `bin/iso.sh anim tmall-genie --motion` | 生成 GIF/MP4，开盖动画完整 |

---

## 2. 游戏 Sim（纯 Lua · 确定性 · 回放）
| # | 项目 | 命令 | 预期 |
|---|---|---|---|
| S1 | 兵线对推 headless | `luajit iso_engine/lib/lua/game/run.lua --script "goto:14,14;pick" --json --replay` | 输出状态 JSON，回放结果一致 |
| S2 | 水晶方块 headless | `luajit game/tetris/run.lua --seed 7 --script "rotate;left:2;hard;wait:40" --history --replay` | 有落子记忆，回放一致 |
| S3 | 确定性 | 同一脚本跑两遍 | 结果完全相同 |

---

## 3. 游戏渲染（LÖVE）+ 动效自检
| # | 项目 | 命令 | 预期 |
|---|---|---|---|
| R1 | 兵线对推 | `love game/love` | 窗口起来，可布兵/技能 |
| R2 | 水晶方块 | `love game/tetris` | 可操作，触屏条/键控 |
| R3 | 抓帧 + 自检 | `CAPTURE_DIR=$HOME/iso_gen/ult AUTO=ult love game/love`；`bin/motion.sh $HOME/iso_gen/ult` | 连拍出帧，运动曲线有峰值（非空/非卡死） |
| R4 | 热重载 | `bin/dev.sh game/tetris` | 存盘即自动重开窗口 |

---

## 4. 走路动画管线（walk_anim，sd.cpp）
| # | 项目 | 命令/检查 | 预期 |
|---|---|---|---|
| A1 | 骨架 | `OUTDIR=... HAND=1 LEGX=1.0 /opt/StaticPy/anim/pose_walk` | 16 张 `f00..f15.png`，含手部 21 点 |
| A2 | LoRA 生效 | 生成日志含 `(400 / 400) LoRA tensors have been applied` | 用 `walkRL_conv`（**不是** `walkRL_diff`，后者 0/320） |
| A3 | 生成 | `POSE_DIR=<骨架> POSE_FLIP=1 CONTROL_STRENGTH=0.55 OUT=... ./dw_anim.sh` | 出 16 帧 gif |
| A4 | 方向 | 看 `anim.gif` 与镜像版 | 无太空步（腿与脸同向）；朝左=镜像 `POSE_FLIP=1` 输出 |
| A5 | 视觉自检 | 拆帧拼条 + `Read` 看图 | 斗篷飘动、斗篷颜色一致、手无重影/异物 |
| A6 | 产物 | `~/walk_{big,small}_{left,right}.gif` | 512×512×16，方向正确 |
| A7 | 换角色配方（维京人） | 按 `WALK_ANIM.md` §9 跑 DreamShaper 8 + `POSE_FLIP=1` + 16 帧 | `viking_walk_{big,small}.gif` 512×512×16，步态正确 |
| A8 | Qwen 单参考逐帧重绘（实验，已否决） | 按 `WALK_ANIM.md` §10 | 人物跨帧漂移，不作为正式产物；改用 A10 |
| A9 | 原生高分辨率 AnimateDiff | `512×672` + ControlNet | 显存不足（need ~16.8GB / free ~15.6GB） |
| A10 | 精灵图法（动画模型出帧 → Nano 4×4 高清重绘） | 按 `WALK_ANIM.md` §11：先用动画模型出动作帧并拼接触表，再把接触表作为 `--ref` 让 Nano 重绘，最后用 StaticPy `cutout → split_grid → align_head → pack_sprites` | `~/iso_gen/nano_sprite{,_small}/staticpy/aligned1024/f00..f15.png` 1024×1024 RGBA；头盔 x=512±0.5，脚底 y=989；运动均值 ~0.12，0/15 静止；帧序与旧 approved GIF 16/16 |
| A11 | 游戏素材专业后处理 | `cutout` 4K → `split_grid` 行优先 → `align_head` → `pack_sprites`；`FLIP=1` 出左向；`flatten`+`frames_to_gif` 预览 | `atlas_{right,left}_4096.png` 4096×4096 RGBA；`manifest_{right,left}.json` 4×4/16 帧/8fps/loop；`preview_white_1024.gif`；左 atlas = 右 atlas 逐格镜像；cell 0 与 `aligned1024/f00.png` RMSE=0 |

> 常见坑：缺 `POSE_FLIP` → 太空步；LoRA 用 `walkRL_diff` → 斗篷死、手糊；提示词大改 → 角色换人。

---

## 5. 判定标准
| 标记 | 含义 |
|---|---|
| ✓ | 通过 |
| ✗ | 失败（记录现象/日志） |
| — | 跳过（不适用/有副作用） |

---

## 6. 已知坑
- **生成并发**：不要同时跑两个 sd.cpp 生成（会 OOM）。
- **量化 `DTYPE`**：只省显存；本机显存充足时反而略慢、文件不缩小（SD1.5 卷积无法块量化）。
- **提示词即角色**：改 `PROMPT` 会换角色；只调细节请改 `NEG`/参数。
- **图片尺寸**：骨架 512×768，生成 `W×H` 会被缩放，改尺寸注意取景。
- **GL 窗口截图**：`import -window` 可能抓不到，用 root 抓取 + 裁剪（见 `AGENTS.md` §6）。

---

## 7. 推荐回归顺序
1. `E1` 对拍 → 2. `S1/S2` Sim 确定性 → 3. `R1/R2` 游戏能跑 → 4. `A1–A6` 动画管线 → 5. 记录结果。

---

## 8. 一键门禁：`bin/test.sh`（改完必跑）

```bash
bin/test.sh            # 全量：Sim + 双引擎抓图 + 动效 + 状态 + golden + API 存在性 + 日志（约 25s）
bin/test.sh sim        # 只跑纯 Lua 玩法用例（秒级，改 Sim 先跑这个）
bin/test.sh love       # 只跑 LÖVE 版抓图链路
bin/test.sh godot      # 只跑 Godot 版抓图链路
bin/test.sh --update   # 重建 golden 基线（**只在确认画面改动是想要的时候用**）
```

七层，缺一层就有一类 bug 抓不到：

| 层 | 判什么 | 抓得住的 bug |
|---|---|---|
| **Sim 用例** `test_sim.lua`（40 断言） | 走位/拾取/胜负/回放确定性 | 玩法逻辑错（选错目标、算错坐标、回放不重现） |
| **动效** `bin/motion.sh` RMSE | 相邻帧平均变化、峰值、近静止帧数 | 没动、动得太弱、卡死 |
| **状态不变式** `test_state.lua`（21 条） | `units`/`props`/`wave`/`score` 等取值合法 | 数值跑飞（NaN、负血、越界） |
| **golden 像素** `test/golden/`（6 PNG） | 关键帧 RMSE ≈ 0 | 画面真的变了但数值对（配色漂移、少画一层） |
| **走线/战斗状态** `test_march.lua`（逐帧轨迹 + 自证） | 每帧 `x/moving/attacking/cd/hp` + 事件的关系 | 倒退、瞬移、静止漂移、凭空出场、攻击无目标、`over` 后仍动 |
| **API 存在性** `game/godot/apicheck.lua` | 源码里每个字面 `Class.method` 在 `ClassDB` 里**存在** + 输入/绘制原语**实调** | 引擎改名/删方法（不必等走到那段代码）、参数个数不对 |
| **日志零脚本错误** `log_gate()` | 两份日志里 `SCRIPT ERROR`/`traceback`/`no method named` = 0 | 跑到了、抛了、又被吞掉（退出码照样 0，画面照样对） |

产物落在 `~/iso_gen/test/{love,godot}/`（禁 `/tmp`），退出码 0/1 可直接进 CI。

### 门禁本身验过是"会红"的（不是摆设）

故意注入 bug → 看是否被抓 → 还原，六种都验过：

| 注入 | 结果 |
|---|---|
| `pick` 永远选第一个（语义错、语法对） | Sim 用例 39 通过 / **1 失败**（"位置变了 pick 结果也变"） |
| 抓图时只画底色（帧数/状态都正常） | **7 项失败**：帧内容全同 + 平均变化 0.0000 + golden RMSE 0.08~0.24 |
| 场外地面偏蓝（数值/动效完全不变） | golden **3 帧全红**（RMSE 0.004~0.015 > 阈值 0.002） |
| 抓图时直接 `return` 不渲染 | 超时 124 + 0/40 帧，整链路红 |
| 走线每帧走 4 倍速（注入 `arena.advance`） | `test_march` **5+ 项红**并指名单位（`left/sword@lane0 0.61→0.73 上限0.0284`）|
| `G.mouse_pos` 改回 `Input.get_mouse_position`（4.x 已删） | **API 门禁红**：`✗ 引擎里没有这个方法: Input.get_mouse_position` + 实调崩 |
| 往日志里塞一行 `SCRIPT ERROR: Invalid call…` | **日志门禁红**（`ERROR: 9 RID allocations leaked` 这类引擎噪声仍判绿，不会误红）|

> **为什么加后两层**：抓图门禁只走「无头连拍」一条路径。`Input.get_mouse_position`
> 在 Godot 4.x 已被删除，但那条分支只有**真的点一下鼠标**才会执行 → 门禁 26 项全绿、
> 窗口一开鼠标一移就崩。`apicheck` 不依赖"运气好走到"，静态扫 + 问 `ClassDB`
> 直接把「写的名字在引擎里还在不在」变成可证伪的断言。

**教训**：只改纯 Lua 逻辑时 `bin/test.sh sim` 秒级就能给出信号；动画面/配色则必须靠 golden，数值断言一点都抓不到。

> **注意：`--update` 会把"当前画面"当成正确画面存下来，包括坏画面。**
> 曾经发生过一次：`bin/test.sh` 起 Godot 时没给 `ISO_ROOT`（Godot 启动会切 cwd），
> 贴图全 `nil` → 单位一个都画不出来，但坐标/血量全对 → 门禁 23 项**全绿**，
> 还把空棋盘存成了 golden。所以：
> - 改渲染后 `--update` 之前**必须先亲眼看一眼**新基线（`read test/golden/*.png`，读不了就 `cp` 进仓库再读）；
> - 资源加载有独立探针：状态 JSON 的 `sprites`/`nbframes`，`sprites=0` 直接红（不看画面也能抓"静默不画"）。

### 逐帧状态：`STATE_EACH=1`

末帧 dump 回答不了"第 29 帧画面对不对"，而画面断言必须按帧对齐：

```bash
AUTO=ult CAPTURE_DIR=$HOME/iso_gen/x CAPTURE_FRAMES=40 \
  STATE_EACH=1 STATE_DUMP=$HOME/iso_gen/x/final.json bin/godot.sh run
# → final_000.json … final_039.json，与 ult_NNN.png 一一对应
```

有了它才能问"这一帧该有几个单位/在不在屏内/有没有压 HUD"——用纯 JSON 就能判，不必读图。

## 9. 谁来做：agent 自动化边界（人类只判观感）

决策（2026-12）：**大部分交给 agent 自动做**；剩下的"角色、走线、战斗状态等复杂部分"人类参与。
但"复杂"不等于"不能机器判"，先按能不能被表达拆三层：

| 类别 | 谁判 | 靠什么 | 覆盖 |
|---|---|---|---|
| 数值 / 结构 | agent | `test_sim.lua`(40) + `test_state.lua`(21) | `hp<=max`、lane 越界、NaN、画布内 |
| **走线 / 战斗状态** | **agent** | **`test_march.lua`（逐帧轨迹）** | 倒退、瞬移、静止漂移、凭空出场、攻击无目标、`cd` 越界、`hp` 回升、`over` 后仍动 |
| 观感 / 手感 / 美术 | **人类** | golden + 连拍逐帧看 + 签收 | 走位好不好看、节奏爽不爽、角色像不像 |

**判据：先问"能不能用轨迹表达"，能就别交给人。** `test_march.lua` 就是把"走线/战斗状态"从肉眼手里抢回来的样板——
这两类错**数值全对、画布也对**（`test_state` 一条都抓不到），但只要留下每帧 `x + moving/attacking/cd/hp + 事件`，就全部可判：

```bash
luajit iso_engine/lib/lua/game/test_march.lua    # 固定 dt=1/60、900 帧、可复现；退出码 0/1
```

人类剩下的部分，落地规矩只有三条：

1. **看的东西必须可复现**：`AUTO=… CAPTURE_DIR=…` 走固定 `dt` + 播种（§3/§8），同样输入永远同样一批帧，人才能说"这次和上次一样/不一样"；
2. **判断要"断言化"**：同一条意见说过两次，就补一条断言进 `check()` / `test_state`；补不了（"不够爽"）才留在人类手里——**人类意见只能减少，不能只增长**；
3. **判定器要自证**：`test_march.lua` 末尾用人造坏轨迹证明 6 类错都抓得住。否则判定器被改弱成"永真"，门禁照样绿——比没有门禁更危险。
