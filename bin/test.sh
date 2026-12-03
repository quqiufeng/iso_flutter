#!/usr/bin/env bash
# test.sh —— 一条命令的自检门禁：Sim 用例 + 抓图成功 + 动效阈值 + 状态不变式 + golden 图比对
#
# 用法：
#   bin/test.sh                  # 全跑（sim + love + godot）
#   bin/test.sh sim              # 只跑纯 Lua 玩法用例（最快，毫秒级）
#   bin/test.sh love             # 只跑 LÖVE 版抓图门禁
#   bin/test.sh godot            # 只跑 Godot 版抓图门禁
#   bin/test.sh --update         # 重刷 golden 基线（**只在确认改动是想要的时候用**）
#
# 退出码：0=全绿；1=有失败。CI/agent 循环里只看这个码。
#
# 分工（为什么是四层而不是只截图）：
#   1) Sim 用例   —— 玩法的"对不对"（数值可证伪，无需窗口，毫秒级）
#   2) 抓图成功   —— 帧数到齐、进程正常退出（拦"卡死"和"跑飞"）
#   3) 动效阈值   —— 真的在动、峰值在哪（拦"画面静止但没报错"）
#   4) 状态不变式 —— 相机/单位/HP 的关系成立（拦"看着像但数值错了"）
#   5) golden 图  —— 逐字节级回归（拦"数值对但画错了"）
#   6) API 存在性 —— 源码里每个 Class.method 都在引擎里（拦"改名/删除"，不必等走到那段代码）
#   7) 日志零脚本错误 —— 拦"跑到了、抛了、又被吞掉"（退出码照样 0 的那种）
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

WORK=${TEST_WORK:-$HOME/iso_gen/test}
GOLDEN=$ROOT/test/golden
FRAMES=${TEST_FRAMES:-40}
update=0
only=""
for a in "$@"; do
  case "$a" in
    --update) update=1 ;;
    sim|love|godot|all) only="$a" ;;
    *) echo "未知参数: $a" >&2; exit 2 ;;
  esac
done
[ -z "$only" ] && only=all

pass=0; failn=0; fails=()
ok()  { pass=$((pass + 1)); }
bad() { failn=$((failn + 1)); fails+=("$1"); printf "  \033[31m✗\033[0m %s" "$1"; [ -n "${2:-}" ] && printf "  \033[2m%s\033[0m" "$2"; printf "\n"; }
chk() { if [ "$2" = "1" ]; then ok; else bad "$1" "${3:-}"; fi; }
section() { printf "\n\033[1m== %s ==\033[0m\n" "$1"; }
info() { printf "  \033[2m· %s\033[0m\n" "$1"; }

# RMSE 归一化值（0=完全相同，1=全不同）
rmse() { compare -metric RMSE "$1" "$2" null: 2>&1 | sed -E 's/.*\((.*)\).*/\1/'; }
# 浮点比较（两种用法，别混）：
#   lt/gt      → 打印 1/0，给 chk 的"是否成立"取值用
#   islt/isgt  → 只用退出码，给 if 用（否则会把 1 漏到屏幕上）
lt()   { awk -v a="$1" -v b="$2" 'BEGIN{print (a+0<b+0)?1:0}'; }
gt()   { awk -v a="$1" -v b="$2" 'BEGIN{print (a+0>b+0)?1:0}'; }
islt() { awk -v a="$1" -v b="$2" 'BEGIN{exit !(a+0<b+0)}'; }
isgt() { awk -v a="$1" -v b="$2" 'BEGIN{exit !(a+0>b+0)}'; }

# ------------------------------------------------------------------ Sim 用例
if [ "$only" = all ] || [ "$only" = sim ]; then
  section "Sim 纯 Lua 用例（玩法正确性）"
  if luajit iso_engine/lib/lua/game/test_sim.lua; then ok; else bad "Sim 用例未通过"; fi

  # 走线 + 战斗状态：数值全对、画布也对，只有逐帧轨迹才看得见的错（倒退/瞬移/卡死/非法状态）
  # 除了要求真实轨迹合法，还要求**判定器自证**（人造坏轨迹必须被抓住），否则判定器被削弱成永真也照样绿
  mout=$(luajit iso_engine/lib/lua/game/test_march.lua 2>&1); mrc=$?
  if [ $mrc -eq 0 ] && echo "$mout" | grep -q "走线 + 战斗状态全部合法"; then
    ok
  else
    bad "走线/战斗状态违反" "$(echo "$mout" | grep '✗' | head -3)"
  fi
  if echo "$mout" | grep -q "判定器自证通过"; then ok; else bad "走线判定器自证失败（判定器本身不可信）"; fi

  # CLI 冒烟：run.lua 的脚本/JSON/回放三个开关都得还能用
  out=$(luajit iso_engine/lib/lua/game/run.lua --script "goto:14,14" --json --replay 2>&1) || true
  if echo "$out" | grep -q '"won":true'; then ok; else bad "run.lua --script goto:14,14 没走到目标" "$(echo "$out" | head -2)"; fi
  if echo "$out" | grep -qiE 'replay|一致|mismatch'; then ok; else bad "run.lua --replay 无输出"; fi
fi

# ------------------------------------------------------------------ 日志门禁
# 退出码和画面都正常、但脚本里抛了异常被吞掉的错，只有日志能看见。
# 引擎自带噪声要排掉（否则永远红）：exit 时的 RID 泄漏、XIM 未就绪、
# "Could not load global script cache"、Vulkan/显卡探测提示。
log_gate() {
  local engine=$1 log=$2
  local pat='SCRIPT ERROR|Lua Error|attempt to (call|index|perform|compare) a nil value|stack traceback|Invalid call|Parse Error|Method not found|no method named|bad argument #'
  local n hits
  hits=$(grep -nE "$pat" "$log" 2>/dev/null | grep -viE 'leaked at exit|RID allocations|script cache')
  if [ -z "$hits" ]; then n=0; else n=$(printf '%s\n' "$hits" | wc -l); fi
  chk "$engine 日志无脚本错误 ($n)" "$([ "$n" -eq 0 ] && echo 1 || echo 0)" "$(printf '%s\n' "$hits" | head -2)"
}

# ------------------------------------------------------------------ 抓图门禁（两个引擎共用同一套判定）
# 参数：引擎名 帧目录 glob 期望帧数 最小平均变化 最小峰值 最大近似静止帧
capture_gate() {
  local engine=$1 dir=$2 glob=$3 want=$4 min_avg=$5 min_peak=$6 max_near=$7

  local n
  n=$(ls "$dir"/$glob 2>/dev/null | wc -l)
  chk "$engine 抓图 帧数到齐 ($n/$want)" "$([ "$n" -eq "$want" ] && echo 1 || echo 0)" "实际 $n"

  # 空帧/黑帧：md5 全同 → 渲染其实没出东西（比"帧数不对"更隐蔽）
  local uniq
  uniq=$(md5sum "$dir"/$glob 2>/dev/null | awk '{print $1}' | sort -u | wc -l)
  chk "$engine 帧内容非全同 ($uniq 种)" "$([ "$uniq" -ge 2 ] && echo 1 || echo 0)" "所有帧一模一样"

  # 动效曲线：解析 bin/motion.sh 的汇总行
  local m avg peak near
  m=$(bin/motion.sh "$dir" "$glob" 2>/dev/null || true)
  avg=$(echo "$m" | sed -nE 's/.*平均变化=([0-9.]+).*/\1/p')
  peak=$(echo "$m" | sed -nE 's/.*峰值=第[0-9]+个间隔\(([0-9.]+)\).*/\1/p')
  near=$(echo "$m" | sed -nE 's/.*近似静止=([0-9]+)\/([0-9]+).*/\1/p')
  chk "$engine 画面确实在动 (平均变化 $avg ≥ $min_avg)" "$(gt "${avg:-0}" "$min_avg")" "$m"
  chk "$engine 有明确运动峰值 (峰值 $peak ≥ $min_peak)" "$(gt "${peak:-0}" "$min_peak")" ""
  local notstill=1; awk -v a="${near:-999}" -v b="$max_near" 'BEGIN{exit !(a+0<=b+0)}' || notstill=0
  chk "$engine 非近似静止过多 (静止 ${near:-?} ≤ $max_near)" "$notstill" ""

  # 状态不变式
  local sj="$dir/${engine}_state.json"   # 与 run_* 里 STATE_DUMP 保持一致
  if [ -s "$sj" ]; then
    if luajit iso_engine/lib/lua/game/test_state.lua "$sj" "$engine"; then ok; else bad "$engine 状态不变式"; fi
  else
    bad "$engine 没写出状态 JSON" "STATE_DUMP 未生效: $sj"
  fi

  # golden 图比对（确定性已由种子+固定步长保证）
  mkdir -p "$GOLDEN"
  local f base
  # 取三张：第一帧（构图/相机）、动效中段、最后一帧
  local picks="1 $((want * 3 / 4)) $want"
  for f in $(ls "$dir"/$glob 2>/dev/null | sort -V | awk -v p="$picks" 'BEGIN{n=split(p,a," ");for(i=1;i<=n;i++)want[a[i]]=1} want[NR]'); do
    base=$(basename "$f")
    local g="$GOLDEN/${engine}_$base"
    if [ "$update" = 1 ]; then
      cp "$f" "$g"; continue
    fi
    if [ ! -f "$g" ]; then
      bad "$engine golden 缺失 ${engine}_$base" "跑 bin/test.sh --update 生成基线"
      continue
    fi
    local d
    d=$(rmse "$g" "$f")
    local hint
    if islt "${d:-1}" 0.002; then hint=""
    elif islt "${d:-1}" 0.01; then hint="与基线略有差异（多为编码/抗锯齿差异，确认是否预期）"
    else hint="画面真的变了（不是编码差异）"; fi
    chk "$engine 回归 ${engine}_$base (RMSE ${d:-?} ≈ 0)" "$(lt "${d:-1}" 0.002)" "$hint"
  done
}

# ------------------------------------------------------------------ LÖVE
run_love() {
  section "LÖVE 版（抓图 + 动效 + 状态 + golden）"
  local dir="$WORK/love"
  rm -rf "$dir"; mkdir -p "$dir"
  local t0 rc
  t0=$SECONDS
  timeout 120 env AUTO=ult CAPTURE_DIR="$dir" CAPTURE_FRAMES="$FRAMES" \
    STATE_DUMP="$dir/love_state.json" xvfb-run -a love game/love >"$WORK/love.log" 2>&1
  rc=$?
  # 退出码 0 = 连拍收满自动退出；124 = 卡住；1 = 报错
  chk "love 进程正常退出（rc=$rc，$((SECONDS - t0))s）" "$([ "$rc" -eq 0 ] && echo 1 || echo 0)" \
    "$([ "$rc" -eq 124 ] && echo '超时=卡死在连拍里' || tail -3 "$WORK/love.log")"
  log_gate love "$WORK/love.log"
  capture_gate love "$dir" 'ult_*.png' "$FRAMES" 0.02 0.06 6
}

# ------------------------------------------------------------------ Godot
run_godot() {
  section "Godot 版（抓图 + 动效 + 状态 + golden）"
  local lib="${LIBGODOT:-$HOME/iso_gen/godot/godot-4.7.2-stable/bin/libgodot.linuxbsd.template_release.x86_64.so}"
  if [ ! -f "$lib" ]; then
    info "跳过：找不到 libgodot（$lib）；设 LIBGODOT=... 再跑"
    return
  fi
  local dir="$WORK/godot"
  rm -rf "$dir"; mkdir -p "$dir"
  local LJ="${GODOT_LJ:-$HOME/iso_gen/godot/host/luajit}"
  # API 存在性门禁：静态扫源码的 Class.method + ClassDB 查存在 + 输入/绘制原语实调。
  # 抓图只走"无头连拍"这一条路径，没走到的分支里写错 API 照样全绿
  # —— Input.get_mouse_position（4.x 已删）就是这么混进来过的，真点一下鼠标才崩。
  local AOUT arc
  AOUT=$(timeout 120 env ISO_ROOT="$PWD" LIBGODOT="$lib" xvfb-run -a "$LJ" game/godot/apicheck.lua 2>&1); arc=$?
  chk "godot API 存在性 + 原语实调" "$([ "$arc" -eq 0 ] && echo 1 || echo 0)" \
    "$( [ "$arc" -eq 124 ] && echo '超时（多半是 pck 缺失/引擎起不来）' || echo "$AOUT" | grep '✗' | head -3 )"

  local rc t0
  t0=$SECONDS
  # ISO_ROOT 必给：Godot 启动会切 cwd，不给就找不到 app/assets/**.png，
  # 贴图全 nil 后单位"静默不画"——画面空、数值全对，gate 会把空棋盘存成 golden。
  timeout 180 env ISO_ROOT="$PWD" LIBGODOT="$lib" AUTO=ult CAPTURE_DIR="$dir" CAPTURE_FRAMES="$FRAMES" \
    STATE_DUMP="$dir/godot_state.json" xvfb-run -a "$HOME/iso_gen/godot/host/luajit" game/godot/main.lua \
    >"$WORK/godot.log" 2>&1
  rc=$?
  chk "godot 进程正常退出（rc=$rc，$((SECONDS - t0))s）" "$([ "$rc" -eq 0 ] && echo 1 || echo 0)" \
    "$([ "$rc" -eq 124 ] && echo '超时' || grep -m2 'ERROR\|主循环' "$WORK/godot.log" | tail -2)"
  log_gate godot "$WORK/godot.log"
  capture_gate godot "$dir" 'ult_*.png' "$FRAMES" 0.005 0.05 25
}

mkdir -p "$WORK"
[ "$only" = all ] || [ "$only" = love ] && run_love
[ "$only" = all ] || [ "$only" = godot ] && run_godot

# ------------------------------------------------------------------ 汇总
printf "\n"
if [ "$failn" -eq 0 ]; then
  printf "\033[32m门禁全绿：%d 项通过\033[0m\n" "$pass"
  [ "$update" = 1 ] && printf "\033[33mgolden 基线已按本次结果重刷：%s\033[0m\n" "$GOLDEN"
  exit 0
fi
printf "\033[31m门禁失败：%d 通过 / %d 失败\033[0m\n" "$pass" "$failn"
for f in "${fails[@]}"; do printf "  - %s\n" "$f"; done
exit 1
