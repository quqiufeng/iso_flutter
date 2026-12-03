-- test_march.lua —— 走线(march) + 战斗状态(combat FSM) 的机器验收
-- 用法：luajit test_march.lua            退出码 0=全绿 / 1=有违反
--
-- 为什么单独一个文件：这两类错误在**数值上都合法**——hp<=max、lane 在棋盘内、
-- 屏幕坐标在画布内、画面也不空，所以 test_state 那套结构不变式抓不到。
-- 只有拿"每帧轨迹"（x + moving/attacking/cd/hp + 事件）才看得见：
--   · 走线：倒退 / 瞬移 / 静止漂移 / 凭空出现在场地中间 / 出棋盘
--   · 战斗状态：攻击却无目标 / cd 越界 / hp 回升 / 死亡后仍留在场 / over 后仍在动
--
-- 分工（对应"大部分交给 agent、人类只判观感"）：
--   机器判：上列**合法性**（这里）
--   人类判：好不好看、手感、走位是否合理（断言表达不了的部分）
-- 判定入口是纯函数 check(trace, dt)，末尾用**人造坏轨迹**自证：既能绿、也能红。
package.path = (arg[0]:gsub("[^/]*$", "")) .. "?.lua;" .. package.path

local C = require("config")
local Battle = require("battle")

local EPS = 1e-6
local DT = 1 / 60

-- ===== 判定：轨迹 → 违反项（唯一入口）=====
local function speedOf(t) return (C.units[t] or {}).speed or 0 end

local function check(trace, dt)
  local v = {}
  local function bad(kind, detail) v[#v + 1] = kind .. (detail and ("：" .. detail) or "") end
  local prev = nil

  for _, snap in ipairs(trace) do
    local deaths = 0
    for _, e in ipairs(snap.events or {}) do
      if e.type == "death" then deaths = deaths + 1 end
    end

    -- ---- 逐帧自洽（不需要上一帧）----
    for _, u in ipairs(snap.units) do
      local tag = string.format("%s/%s@lane%d x=%.2f", u.side, u.type, u.lane, u.x)
      if not (u.lane >= 0 and u.lane <= snap.rows - 1) then bad("lane 越界", tag) end
      if not (u.x >= 0.5 - EPS and u.x <= snap.cols - 0.5 + EPS) then bad("单位出棋盘", tag) end
      if not (u.hp > 0) then bad("场上单位 hp<=0（结算没清掉）", tag) end
      if not (u.cd >= -EPS and u.cd <= u.rate + EPS) then
        bad("cd 越界", string.format("%s cd=%.3f rate=%.3f", tag, u.cd, u.rate))
      end
      -- 攻击必须有目标在射程内；本帧有死亡则跳过（目标刚被打死并结算掉，是正常的）
      if u.attacking and deaths == 0 then
        local found = false
        for _, o in ipairs(snap.units) do
          if o.side ~= u.side and o.lane == u.lane
            and math.abs(o.x - u.x) <= u.range + 1e-4 then found = true; break end
        end
        if not found then bad("攻击却无目标在射程内", tag) end
      end
    end

    -- ---- 跨帧（需要上一帧）----
    if prev then
      -- 匹配同一单位：side+type+lane 相同里取最近 x；同一 tick 里位置不可能跳太远
      local used, pairs = {}, {}
      for _, a in ipairs(prev.units) do
        -- 先数候选：唯一候选就强制配对（否则"倒退/瞬移"会被误当成出生+死亡，等于放过真正要抓的错）
        local cands, bestI, bestD = 0, nil, math.huge
        for i, b in ipairs(snap.units) do
          if not used[i] and b.side == a.side and b.type == a.type and b.lane == a.lane then
            cands = cands + 1
            local d = math.abs(b.x - a.x)
            if d < bestD then bestD, bestI = d, i end
          end
        end
        -- 多候选时按一帧最大位移取近的，避免同型同 lane 换位误判
        if bestI and (cands == 1 or bestD <= speedOf(a.type) * dt * 1.5 + 1e-4) then
          used[bestI] = true
          pairs[#pairs + 1] = { a = a, b = snap.units[bestI] }
        end
      end

      for _, p in ipairs(pairs) do
        local a, b = p.a, p.b
        local dx = b.x - a.x
        local tag = string.format("%s/%s@lane%d %.2f→%.2f", b.side, b.type, b.lane, a.x, b.x)
        -- 走线方向：左方只增、右方只减（没有击退，就不该倒退）
        if b.side == "left" and dx < -EPS then bad("走线倒退（左方）", tag) end
        if b.side == "right" and dx > EPS then bad("走线倒退（右方）", tag) end
        -- 每帧位移上限：抓 speed 误用 / 传送
        local cap = speedOf(b.type) * dt + 1e-4
        if math.abs(dx) > cap then
          bad("单帧位移超速（瞬移）", string.format("%s 上限%.4f", tag, cap))
        end
        -- moving 是本帧的运动标记：为 false 就必须没动
        if not b.moving and math.abs(dx) > EPS then bad("标记静止却在漂移", tag) end
        -- 血量单调：不许回升（抓"治疗误当伤害"/双重结算）
        if b.hp > a.hp + EPS then
          bad("hp 回升", string.format("%s/%s@lane%d %.1f→%.1f", b.side, b.type, b.lane, a.hp, b.hp))
        end
      end

      -- 新出现的单位只能来自合法出生点（左 0.5 布兵 / 右 cols-0.5 刷波）
      local matched = {}
      for _, p in ipairs(pairs) do matched[p.b] = true end
      for i, b in ipairs(snap.units) do
        if not matched[b] then
          -- 单位出生的那一帧就已经走了一步，所以按"出生点 + 一步"判定
          local one = speedOf(b.type) * dt + 1e-4
          local legal = (b.side == "left" and math.abs(b.x - 0.5) <= one)
            or (b.side == "right" and math.abs(b.x - (snap.cols - 0.5)) <= one)
          if not legal then
            bad("单位凭空出现在场地中间", string.format("%s/%s@lane%d x=%.2f", b.side, b.type, b.lane, b.x))
          end
        end
      end

      -- 基地血量单调 + over 后彻底冻结
      for _, s in ipairs({ "left", "right" }) do
        if snap.bases[s].hp > prev.bases[s].hp + EPS then bad("基地 hp 回升", s) end
      end
      if prev.over then
        if snap.tick ~= prev.tick then bad("over 后 tick 仍在推进", tostring(snap.tick)) end
        if #snap.units ~= #prev.units then bad("over 后单位数变化", tostring(#snap.units)) end
      end
    end

    prev = snap
  end

  -- 终局一致性：声称结束就必须有一方基地被打掉
  local last = trace[#trace]
  if last and last.over then
    if not (last.bases.left.hp <= 0 or last.bases.right.hp <= 0) then
      bad("over=true 但双方基地都还在")
    end
  end
  return v
end

-- ===== 真轨迹：headless 固定步长（可复现）=====
local function buildTrace()
  local w = Battle.new({ rows = C.rows, cols = C.cols })
  w:deploy(0, "sword"); w:deploy(1, "archer"); w:deploy(2, "mage"); w:deploy(1, "sword")
  local trace = {}
  for i = 1, 900 do
    if i == 180 then w:ultimate() end
    if i == 240 then w:whirlwind() end
    w:step(DT)
    local s = w:state()
    s.events = {}                                   -- 快照要连事件一起留（判"攻击无目标"要用）
    for _, e in ipairs(w.events) do s.events[#s.events + 1] = { type = e.type } end
    trace[#trace + 1] = s
  end
  return trace
end

-- ===== 自证：人造坏轨迹必须被抓住 =====
-- 判定器自己有 bug 时，它会对好轨迹也报错（吵闹）或对坏轨迹静默（危险）。两头都要测。
local function selfTest()
  local fails = 0
  local function snap(units, extra)
    local s = { tick = (units[1] and units[1].tick) or 1, rows = 5, cols = 10, units = units,
      bases = { left = { hp = 100, max = 100 }, right = { hp = 100, max = 100 } }, events = {} }
    for k, x in pairs(extra or {}) do s[k] = x end
    return s
  end
  local function u()
    return { side = "left", type = "sword", lane = 0, x = 1.0, hp = 70, cd = 0,
      moving = true, attacking = false, range = 1.2, rate = 0.8 }
  end
  -- 好轨迹：每帧 +speed*dt
  local step = C.units.sword.speed * DT
  local good = {}
  for i = 0, 5 do
    local a = u(); a.x = 1.0 + i * step; a.tick = i + 1
    good[#good + 1] = snap({ a })
  end
  if #check(good, DT) ~= 0 then
    print("  \27[31m✗\27[0m 判定器对合法轨迹报错（太吵）：" .. check(good, DT)[1])
    fails = fails + 1
  end

  local cases = {
    { "走线倒退", function(c)
        local b = u(); b.x = 1.0 + step; b.tick = 2
        local c2 = u(); c2.x = 1.0 - step; c2.tick = 3      -- 往回走
        return { snap({ b }), snap({ c2 }) }
      end },
    { "瞬移", function(c)
        local b = u(); b.x = 1.0 + step; b.tick = 2
        local c2 = u(); c2.x = 1.0 + step + 3.0; c2.tick = 3  -- 一帧跨 3 格
        return { snap({ b }), snap({ c2 }) }
      end },
    { "标记静止却在漂移", function()
        local b = u(); b.x = 1.0 + step; b.tick = 2; b.moving = false
        local c2 = u(); c2.x = 1.0 + step * 2; c2.tick = 3; c2.moving = false
        return { snap({ b }), snap({ c2 }) }
      end },
    { "hp 回升", function()
        local b = u(); b.x = 1.0 + step; b.tick = 2; b.hp = 60
        local c2 = u(); c2.x = 1.0 + step * 2; c2.tick = 3; c2.hp = 70
        return { snap({ b }), snap({ c2 }) }
      end },
    { "攻击却无目标在射程内", function()
        local a = u(); a.attacking = true; a.moving = false; a.tick = 1   -- 场上只有自己
        return { snap({ a }) }
      end },
    { "单位凭空出现在场地中间", function()
        local b = u(); b.x = 1.0 + step; b.tick = 2
        local c2 = u(); c2.x = 1.0 + step * 2; c2.tick = 3         -- 同一个继续走
        local ghost = u(); ghost.x = 5.5; ghost.tick = 3           -- 场地中间冒出来
        return { snap({ b }), snap({ c2, ghost }) }
      end },
  }
  for _, cs in ipairs(cases) do
    local name, mk = cs[1], cs[2]
    local got = check(mk(), DT)
    local hit = false
    for _, m in ipairs(got) do if m:find(name, 1, true) then hit = true end end
    if hit then
      -- ok：坏轨迹被抓住
    else
      print(string.format("  \27[31m✗\27[0m 判定器漏掉了坏轨迹：%s（实际报 %d 项）", name, #got))
      fails = fails + 1
    end
  end
  return fails
end

-- ===== 跑 =====
local trace = buildTrace()
local v = check(trace, DT)
local st = trace[#trace]

if #v == 0 then
  local kinds = {}
  for _, s in ipairs(trace) do for _, un in ipairs(s.units) do kinds[un.type] = true end end
  local nk = 0
  for _ in pairs(kinds) do nk = nk + 1 end
  print(string.format("  \27[32m✓\27[0m 走线 + 战斗状态全部合法（%d 帧 / %d 兵种 / 终局 wave=%d over=%s）",
    #trace, nk, st.wave, tostring(st.over)))
else
  for i, m in ipairs(v) do
    if i <= 12 then print("  \27[31m✗\27[0m " .. m) end
  end
  if #v > 12 then print(string.format("  …还有 %d 项", #v - 12)) end
  print(string.format("  \27[31m✗\27[0m 走线/战斗状态违反 %d 项", #v))
end

local sf = selfTest()
if sf > 0 then
  print(string.format("  \27[31m✗\27[0m 判定器自证失败 %d 项（判定器本身不可信）", sf))
end

if #v == 0 and sf == 0 then
  print("  \27[32m✓\27[0m 判定器自证通过（6 类坏轨迹全部抓住）")
  os.exit(0)
end
os.exit(1)
