-- test_sim.lua —— Sim 的"考试题"（纯 Lua，无渲染、无窗口，毫秒级）
-- 用法：luajit test_sim.lua [-v]       退出码 0=全绿，1=有失败
--
-- 为什么要有：Sim 是 LÖVE 与 Godot 两套渲染**共用**的纯 Lua 玩法层，
-- 它坏了两个引擎一起坏，而画面测试只能告诉你"在动"，不能告诉你"对"。
-- 这里断言的是**可证伪的数值**（坐标/帧数/胜负/确定性），不是"看起来还行"。
package.path = (arg[0]:gsub("[^/]*$", "")) .. "?.lua;" .. package.path
local sim = require("sim")

local dt = 1 / 60
local verbose, pass, fail, failed = false, 0, 0, {}

local function ok(name, cond, detail)
  if cond then
    pass = pass + 1
    if verbose then print(string.format("  \27[32m✓\27[0m %s", name)) end
  else
    fail = fail + 1
    failed[#failed + 1] = { name = name, detail = detail or "" }
    print(string.format("  \27[31m✗\27[0m %s  %s", name, detail or ""))
  end
end

-- 浮点比较（Sim 是浮点积分，逐位相等不该拿来当默认标准）
local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-9) end

-- 跑一段脚本，返回最终 state
local function run(steps, fn)
  local g = sim.new()
  for _ = 1, steps do
    if fn then fn(g) end
    g:step(dt)
  end
  return g, g:state()
end

--------------------------------------------------------------------- 初始化
do
  local g = sim.new()
  local s = g:state()
  ok("新局 tick=0", s.tick == 0, "tick=" .. s.tick)
  ok("新局 未获胜", s.won == false)
  ok("新局 无选中", s.selected == nil)
  ok("新局 主角在原点", near(s.player.x, 0) and near(s.player.y, 0),
    string.format("(%.3f,%.3f)", s.player.x, s.player.y))
  ok("新局 有目标点", s.goal ~= nil and s.goal.x == 14 and s.goal.y == 14)
  ok("新局 有物件", #s.props == 5, "#props=" .. #s.props)
  ok("新局 有 NPC", #s.npcs == 2, "#npcs=" .. #s.npcs)
end

--------------------------------------------------------------------- 步进
do
  local _, s = run(60)
  ok("60 步 → tick=60", s.tick == 60, "tick=" .. s.tick)
  local _, s1 = run(1)
  ok("1 步 → tick=1", s1.tick == 1, "tick=" .. s1.tick)
end

--------------------------------------------------------------------- 输入 / 边界
do
  local g = run(30, function(g) g.keys.right = true end)
  local s = g:state()
  ok("按住 right → x 增大", s.player.x > 1.0, string.format("x=%.3f", s.player.x))
  ok("按住 right → y 也增大（斜向投影）", s.player.y > 0.1, string.format("y=%.3f", s.player.y))

  -- 长按不越界：arena 是 ±size 的方框，边界必须夹住（否则角色会走出地图）
  local g2 = run(4000, function(g) g.keys.right = true end)
  local s2 = g2:state()
  local size = g2.world.size
  ok("长时间移动 不越界", math.abs(s2.player.x) <= size + 1e-6 and math.abs(s2.player.y) <= size + 1e-6,
    string.format("(%.2f,%.2f) size=%d", s2.player.x, s2.player.y, size))
  ok("长时间移动 仍被边界推进（不是卡死）", near(math.abs(s2.player.x), size, 0.5),
    string.format("x=%.2f size=%d", s2.player.x, size))

  -- 松开键必须真的停住（残留 keys 是典型 bug）
  local g3 = sim.new()
  g3:key("right", true); g3:tickN(10, dt); g3:key("right", false)
  local x0 = g3.player.x
  g3:tickN(30, dt)
  ok("松开键 → 停住", near(g3.player.x, x0, 1e-6),
    string.format("%.6f → %.6f", x0, g3.player.x))
end

--------------------------------------------------------------------- 胜负
do
  local g = sim.new()
  g:goto(14, 14, dt)
  local s = g:state()
  ok("走到目标 → won=true", s.won == true, string.format("pos=(%.2f,%.2f)", s.player.x, s.player.y))
  ok("走到目标 花了有限帧", s.tick < 600, "tick=" .. s.tick)

  local g2 = sim.new()
  g2:goto(-14, 14, dt)
  ok("走到非目标点 → won=false", g2:state().won == false)
end

--------------------------------------------------------------------- pick
do
  local g = sim.new()
  g:act("pick")
  local s = g:state()
  ok("pick 选中了物件", s.selected ~= nil and s.selected >= 1)

  -- 选中项 = 距离最近的那个（对着坐标算一遍）
  local best, bd = nil, math.huge
  for i, p in ipairs(g.world.props) do
    local d = (p.x - g.player.x) ^ 2 + (p.y - g.player.y) ^ 2
    if d < bd then bd, best = d, i end
  end
  ok("pick 选的是最近物", s.selected == best,
    string.format("selected=%s 最近=%s", tostring(s.selected), tostring(best)))

  -- 走到角落再 pick，选中项应随位置变化（证明它真的按距离算）
  local g2 = sim.new()
  g2:goto(-14, -14, dt)
  g2:act("pick")
  ok("位置变了 pick 结果也变", g2:state().selected ~= s.selected,
    string.format("原点选=%s 角落后选=%s", tostring(s.selected), tostring(g2:state().selected)))
end

--------------------------------------------------------------------- 暂停
do
  local g = sim.new()
  local x0, y0 = g.npcs[1].x, g.npcs[1].y
  g:pauseNpcs(true)
  g:tickN(120, dt)
  local s = g:state()
  ok("pauseNpcs → NPC 冻结", near(s.npcs[1].x, x0, 1e-9) and near(s.npcs[1].y, y0, 1e-9),
    string.format("(%.4f,%.4f) → (%.4f,%.4f)", x0, y0, s.npcs[1].x, s.npcs[1].y))
  ok("pauseNpcs → 状态里 paused=true", s.npcs[1].paused == true)

  -- 暂停 NPC 不能连主角一起停（拦"一刀切"改坏）
  g:key("right", true); g:tickN(30, dt); g:key("right", false)
  ok("pauseNpcs → 主角仍能动", g.player.x > 1.0, string.format("x=%.3f", g.player.x))

  local g2 = sim.new()
  local n0 = { x = g2.npcs[1].x, y = g2.npcs[1].y }
  g2:tickN(120, dt)
  ok("未暂停 → NPC 会动",
    not (near(g2.npcs[1].x, n0.x, 1e-9) and near(g2.npcs[1].y, n0.y, 1e-9)),
    string.format("(%.4f,%.4f) 没动", g2.npcs[1].x, g2.npcs[1].y))
end

--------------------------------------------------------------------- 多角色
do
  local g = sim.new({ npcs = 25 })
  ok("opts.npcs=25 → 生成 25 个", #g.npcs == 25, "#npcs=" .. #g.npcs)
  g:tickN(60, dt)
  local inside = true
  for _, n in ipairs(g.npcs) do
    if math.abs(n.x) > g.world.size + 1e-6 or math.abs(n.y) > g.world.size + 1e-6 then inside = false end
  end
  ok("25 个 NPC 跑 60 帧 全在图内", inside)
end

--------------------------------------------------------------------- 确定性（最重要）
do
  -- 同脚本跑两遍 → 状态 JSON 逐字节相同。
  -- 这条一旦红，说明玩法层混进了 math.random / 时间 / 迭代序等不确定源，
  -- 回放、录屏比对、golden 图比对全部失效。
  local function scripted()
    local g = sim.new()
    g:key("right", true); g:tickN(40, dt); g:key("right", false)
    g:act("pick")
    g:key("up", true); g:tickN(25, dt); g:key("up", false)
    g:pauseNpcs(true); g:tickN(20, dt)
    g:goto(14, 14, dt)
    return g:json()
  end
  local a, b = scripted(), scripted()
  ok("同脚本两遍 → 状态完全一致", a == b,
    a == b and "" or "长度 " .. #a .. " vs " .. #b .. "（有不确定源）")
end

--------------------------------------------------------------------- 回放
do
  -- 输入记录重放：从新局按 log 复现 → 终局一致
  local g = sim.new()
  g:key("right", true); g:tickN(50, dt); g:key("right", false)
  g:act("pick")
  g:key("up", true); g:tickN(30, dt); g:key("up", false)
  local live = g:json()

  local r = sim.replay(g.log, dt, g.opts)
  ok("回放 终局 tick 一致", r.tick == g.tick, string.format("%d vs %d", r.tick, g.tick))
  ok("回放 终局坐标一致", near(r.player.x, g.player.x, 1e-6) and near(r.player.y, g.player.y, 1e-6),
    string.format("(%.6f,%.6f) vs (%.6f,%.6f)", r.player.x, r.player.y, g.player.x, g.player.y))
  ok("回放 选中项一致", r.selected == g.selected,
    tostring(r.selected) .. " vs " .. tostring(g.selected))
end

--------------------------------------------------------------------- 状态契约
do
  -- state() 是给测试/agent 看的对外契约：字段缺失会让断言静默失效，
  -- 所以这里显式锁字段（加字段自由，删字段必须报错）。
  local s = sim.new():state()
  local has = {}
  for k, _ in pairs(s) do has[k] = true end
  -- 必有键：下游断言/日志/回放比对都直接读，缺一个就是破坏契约。
  for _, k in ipairs({ "tick", "player", "npcs", "won", "goal", "props" }) do
    ok("state 必有字段 " .. k, has[k] == true, "缺失")
  end
  -- 可空键：selected 语义是"没选中"= nil，Lua 里 nil 不建键，属正常。
  -- 断言它只会是 nil 或合法下标（拦"选中了不存在的物件"这类脏值）。
  local g = sim.new(); g:act("pick")
  local sel0, sel1 = sim.new():state().selected, g:state().selected
  ok("selected 新局为 nil", sel0 == nil, tostring(sel0))
  ok("selected pick 后是合法下标", type(sel1) == "number" and sel1 >= 1 and sel1 <= #g.world.props,
    tostring(sel1))
  ok("state.player 含 x/y/r", s.player.x and s.player.y and s.player.r)
  ok("state 可 JSON 序列化", type(sim.new():json()) == "string"
    and sim.new():json():sub(1, 1) == "{")
end

--------------------------------------------------------------------- 汇总
print("")
if fail == 0 then
  print(string.format("\27[32mSim 用例全绿：%d 通过\27[0m", pass))
  os.exit(0)
end
print(string.format("\27[31mSim 用例失败：%d 通过 / %d 失败\27[0m", pass, fail))
for _, f in ipairs(failed) do print("  - " .. f.name .. (f.detail ~= "" and ("  " .. f.detail) or "")) end
os.exit(1)
