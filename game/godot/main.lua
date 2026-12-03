-- game/godot/main.lua —— Godot 版等距「兵线对推」
-- 与 game/love/main.lua 是**两套独立代码**：Sim 复用同一份纯 Lua（iso_engine/lib/lua/game），
-- 渲染 / 输入 / 抓帧全部走 game/godot/godot.lua（纯 LuaJIT FFI 驱动 libgodot，无 GDScript、无中间层）。
--
-- 运行（窗口）：game/godot/run.sh
-- 无头抓图：  AUTO=ult CAPTURE_DIR=~/iso_gen/gd_ult game/godot/run.sh
-- 单帧截图：  OUT=~/iso_gen/gd.png FRAMES=90 game/godot/run.sh
package.path = "game/godot/?.lua;iso_engine/lib/lua/game/?.lua;iso_engine/lib/lua/?.lua;" .. package.path

local G = require("godot")
local battle = require("battle")
local C = require("config")
local sim = require("sim")          -- 顶部载入：Godot 启动后会切 cwd，运行时再 require 会找不到

local ROOT = os.getenv("ISO_ROOT") or "."
local W = tonumber(os.getenv("ISO_W") or "1280")
local H = tonumber(os.getenv("ISO_H") or "800")
local FY = 0.78                                  -- 竖向压扁（俯视 3/4）

-- 构图常量：HUD 占顶部一条带，角色贴图从脚底 y 往上长 SPR_ROWS*cam.s。
-- 这两个数必须和 drawUnit 一致，否则最上排角色会被 HUD 裁掉（曾经就裁了）。
local HUD_H = 52                                 -- 两行文字 10..48，留 4px 余量
local SPR_ROWS = 1.5                             -- 角色贴图高 = SPR_ROWS * cam.s

local CAP_DIR = os.getenv("CAPTURE_DIR")
local CAP_FRAMES = tonumber(os.getenv("CAPTURE_FRAMES") or "40")
local AUTO = os.getenv("AUTO")                   -- ult | whirl
local OUT = os.getenv("OUT")
local FRAMES = tonumber(os.getenv("FRAMES") or (CAP_DIR and "420" or "0"))   -- 0 = 一直跑
local FIXED = (CAP_DIR or OUT) ~= nil            -- 无人值守 → 固定步长（可复现）
local DT = 1 / 60

G.boot({ width = W, height = H, title = "iso battle · godot", bg = { 0.94, 0.94, 0.92, 1 } })

local font = G.load_font(os.getenv("HOME") .. "/.local/share/fonts/TsangerJinKai/TsangerJinKai02-W05.ttf")

-- ===== 资源 =====
-- 先探文件存在再 load（缺文件时 Godot 会打 ERROR 噪声）
local function has(p)
  local f = io.open(ROOT .. "/" .. p, "rb"); if not f then return false end; f:close(); return true
end
local function tex(p)
  if not has(p) then return nil end
  local ok, t = pcall(G.load_texture, ROOT .. "/" .. p)
  return ok and t or nil
end
local SPR = {}                                   -- app/assets/sprites/*.png
for _, n in ipairs({ "castle_blue", "castle_red", "sword", "archer", "mage", "goblin", "shooter", "ogre" }) do
  SPR[n] = tex("app/assets/sprites/" .. n .. ".png")
end
-- Nano Banana 关键帧（game/love/assets/nb/knight_<anim>_<i>.png）
local NB = {}
for _, a in ipairs({ "walk", "attack", "whirl", "ult" }) do
  local list = {}
  for i = 0, 7 do
    local t = tex("game/love/assets/nb/knight_" .. a .. "_" .. i .. ".png")
    if not t then break end
    list[#list + 1] = t
  end
  if #list > 0 then NB[a] = list end
end
NB.idle = NB.walk

-- ===== 等距投影 =====
local game                                     -- 先声明：fit() 要用
local cam = { ox = 0, oy = 0, s = 40 }
local function sx(x, y) return cam.ox + x * cam.s, cam.oy + y * FY * cam.s end
-- 取景：把"HUD 以下的可用带"当成画布，棋盘 + 角色整体在里面居中。
-- 原公式按 (rows + 1.3) * FY 折算角色高度，与 drawUnit 实际用的 1.5*cam.s 不符，
-- 结果最上排角色顶到 y=22（HUD 下沿 52）被白条裁掉半个头。
-- 现在直接按真实几何定：总高 = rows*FY + SPR_ROWS（都以 cam.s 为单位）。
local function fit()
  local cols, rows = game.cols, game.rows
  local avail = H - HUD_H
  local totalRows = rows * FY + SPR_ROWS
  cam.s = math.min(W * 0.86 / cols, avail / totalRows)
  cam.ox = W / 2 - cols / 2 * cam.s
  -- 角色向上突出 SPR_ROWS 行：脚底基准线要让最上排贴图顶恰好落在 HUD_H 之下
  cam.oy = HUD_H + SPR_ROWS * cam.s + (avail - totalRows * cam.s) / 2
end

-- ===== 确定性伪随机（只给特效层，不碰 Sim）=====
local rnd_seed = 12345
local function rnd()
  rnd_seed = (1103515245 * rnd_seed + 12345) % 2147483648
  return rnd_seed / 2147483648
end

-- ===== 手感 / juice（只消费 Sim 事件流）=====
local POPS, PARTS = {}, {}
local BANNER, COMBO = nil, { n = 0, t = 0 }
local ULT_FX, FLASH_T, SHAKE, HITSTOP = nil, 0, 0, 0
local ULT_DUR, WHIRL_DUR = 1.1, 0.75
local sel = "sword"
local TYPESEL = { ["1"] = "sword", ["2"] = "archer", ["3"] = "mage" }
local T = 0                                      -- 逻辑时间

local function reset()
  game = battle.new({ cols = 10, rows = 8 })
  POPS, PARTS, ULT_FX = {}, {}, nil
  BANNER, COMBO = nil, { n = 0, t = 0 }
  FLASH_T, SHAKE, HITSTOP = 0, 0, 0
  fit()
end

local function spawnParts(x, y, n, side)
  for _ = 1, n do
    PARTS[#PARTS + 1] = { x = x, y = y,
      vx = (rnd() - 0.5) * 90, vy = -rnd() * 110 - 20, t = 0,
      life = 0.5 + rnd() * 0.3,
      col = side == "left" and { 0.45, 0.65, 1, 1 } or { 1, 0.5, 0.45, 1 } }
  end
end

-- ===== 截图钩子（AUTO 连拍）=====
local capLeft, capName, capDirMade = 0, "cap", false
local function capBegin(name)
  if not CAP_DIR then return end
  if not capDirMade then os.execute("mkdir -p '" .. CAP_DIR .. "'"); capDirMade = true end
  capName, capLeft = name or "cap", CAP_FRAMES
end

-- ===== 状态内省（STATE_DUMP=路径 → 落一份渲染侧状态 JSON）=====
-- 为什么：看图只能判断"像不像"，判断不了"相机偏了/角色少了一个/粒子泄漏"。
-- 有了它，测试可以对**数值**断言（cam.s、units、parts），失败能直接说是哪一项。
local STATE_DUMP = os.getenv("STATE_DUMP")
local function stateTable(frame)
  local units = {}
  for i, u in ipairs(game.units) do
    local px, py = sx(u.x, u.lane)          -- 顺带把屏幕坐标算出来：画面对不对，先看投影对不对
    units[i] = { x = u.x, lane = u.lane, side = u.side, kind = u.kind,
                 hp = u.hp, max = u.max, sx = px, sy = py }
  end
  return {
    engine = "godot", frame = frame,
    cam = { ox = cam.ox, oy = cam.oy, s = cam.s },
    board = { rows = game.rows, cols = game.cols },
    resource = game.resource, wave = game.wave,
    over = game.over, winner = game.winner,
    bases = { left = game.bases.left.hp, right = game.bases.right.hp },
    units = units, nparts = #PARTS, npops = #POPS,
    geom = { hudH = HUD_H, sprRows = SPR_ROWS, canvas = { w = W, h = H } },
    -- 资源计数：贴图/动画帧一个都没加载时，单位会"静默消失"而数值全对
    -- （ISO_ROOT 没设、cwd 被引擎切走就是这么炸的），所以把它变成可断言的量
    sprites = (function() local n = 0 for _ in pairs(SPR) do n = n + 1 end return n end)(),
    nbframes = (function() local n = 0 for _, a in ipairs({ "walk", "attack", "whirl", "ult" }) do
      if NB[a] then n = n + #NB[a] end end return n end)(),
  }
end
local STATE_EACH = os.getenv("STATE_EACH")   -- STATE_EACH=1 → 每个抓图帧另存一份 _NNN.json
local function dumpState(frame)
  if not STATE_DUMP then return end
  local f = io.open(STATE_DUMP, "w")
  if f then f:write(sim.encode(stateTable(frame))); f:close() end
end
-- 逐帧状态：末帧 dump 答不了"第 29 帧画面对不对"，而画面断言恰恰要按帧对齐
local function dumpStateAt(frame, idx)
  if not (STATE_EACH and STATE_DUMP) then return end
  local base = STATE_DUMP:gsub("%.json$", "")        -- 追加序号要替换扩展名，不是接在后面
  local f = io.open(string.format("%s_%03d.json", base, idx), "w")
  if f then f:write(sim.encode(stateTable(frame))); f:close() end
end

-- ===== 技能 =====
local function fireUlt()
  if not game:ultimate() then return end
  local lead
  for _, u in ipairs(game.units) do
    if u.side == "left" and u.hp > 0 and (not lead or u.x > lead.x) then lead = u end
  end
  local x, y
  if lead then lead._castUlt = ULT_DUR; x, y = sx(lead.x, lead.lane)
  else x, y = sx(1, game.rows / 2) end
  ULT_FX = { x = x, y = y, t = 0, life = ULT_DUR, sparks = {} }
  for k = 1, 18 do
    local ang = rnd() * 6.283
    ULT_FX.sparks[k] = { dx = math.cos(ang), dy = math.sin(ang) * FY, s = 1.5 + rnd() * 2.5 }
  end
  capBegin("ult")
end

local function fireWhirl()
  if not game:whirlwind() then return end
  for _, u in ipairs(game.units) do
    if u.side == "left" and u.hp > 0 then u._whirl = WHIRL_DUR end
  end
  capBegin("whirl")
end

-- ===== 每帧：Sim 推进 + 消费事件 + 衰减 juice =====
local autoT = AUTO and 1.2 or nil
local function stepJuice(d)
  HITSTOP = math.max(0, HITSTOP - d)
  SHAKE = math.max(0, SHAKE - d * 45)
  FLASH_T = math.max(0, FLASH_T - d)
  if BANNER then BANNER.t = BANNER.t + d; if BANNER.t > BANNER.life then BANNER = nil end end
  COMBO.t = math.max(0, COMBO.t - d); if COMBO.t <= 0 then COMBO.n = 0 end
  for _, ev in ipairs(game.events) do
    if ev.type == "hit" and ev.target then
      local t = ev.target
      t._flash = 0.16
      local x, y = sx(t.x, t.lane)
      POPS[#POPS + 1] = { x = x, y = y - 2.0 * cam.s, val = math.max(1, math.floor(ev.amt + 0.5)), t = 0 }
      spawnParts(x, y - 1.2 * cam.s, 3, t.side)
    elseif ev.type == "death" and ev.unit then
      local u = ev.unit
      local x, y = sx(u.x, u.lane)
      spawnParts(x, y - 1.2 * cam.s, 12, u.side)
      if u.side == "right" then
        COMBO.n = COMBO.n + 1; COMBO.t = 2.0; COMBO.x = x; COMBO.y = y
        HITSTOP = math.max(HITSTOP, 0.07)
      end
    elseif ev.type == "wave" then
      BANNER = { text = "第 " .. ev.n .. " 波", t = 0, life = 1.2 }
    elseif ev.type == "base" then
      SHAKE = math.max(SHAKE, 8); FLASH_T = math.max(FLASH_T, 0.18)
    end
  end
  for i = #PARTS, 1, -1 do
    local p = PARTS[i]; p.t = p.t + d; p.x = p.x + p.vx * d; p.vy = p.vy + 320 * d; p.y = p.y + p.vy * d
    if p.t > p.life then table.remove(PARTS, i) end
  end
  for i = #POPS, 1, -1 do local p = POPS[i]; p.t = p.t + d; if p.t > 0.9 then table.remove(POPS, i) end end
end

local function update(d)
  T = T + d
  -- AUTO 无人值守：到点布兵 + 触发技能
  if autoT then
    autoT = autoT - d
    if autoT <= 0 then
      for i = 1, 5 do game:deploy(math.min(game.rows - 1, i - 1), "sword") end
      if AUTO == "ult" then fireUlt() elseif AUTO == "whirl" then fireWhirl() end
      autoT = nil
    end
  end
  if not game.over then
    game:step(HITSTOP > 0 and d * 0.15 or d)      -- 击杀顿帧
  end
  stepJuice(d)
  for _, u in ipairs(game.units) do
    if u._flash then u._flash = u._flash - d; if u._flash <= 0 then u._flash = nil end end
    if u._castUlt then u._castUlt = u._castUlt - d; if u._castUlt <= 0 then u._castUlt = nil end end
    if u._whirl then u._whirl = u._whirl - d; if u._whirl <= 0 then u._whirl = nil end end
  end
  if ULT_FX then
    ULT_FX.t = ULT_FX.t + d
    if not ULT_FX.impacted and ULT_FX.t >= 0.45 * ULT_FX.life then
      ULT_FX.impacted = true; SHAKE = 15; FLASH_T = 0.3
    end
    if ULT_FX.t > ULT_FX.life then ULT_FX = nil end
  end
  -- 交互：1/2/3 选兵、空格大招、W 旋斩、R 重开、鼠标点左半场布兵
  if G.key_pressed("1") then sel = TYPESEL["1"] end
  if G.key_pressed("2") then sel = TYPESEL["2"] end
  if G.key_pressed("3") then sel = TYPESEL["3"] end
  if G.key_pressed("r") then reset() end
  if not game.over then
    if G.key_pressed("space") or G.key_pressed("q") then fireUlt()
    elseif G.key_pressed("w") then fireWhirl() end
  end
  if G.mouse_clicked(1) and not game.over then
    local mx, my = G.mouse_pos()
    local gx, gy = (mx - cam.ox) / cam.s, (my - cam.oy) / (cam.s * FY)
    if gx < game.cols / 2 then
      game:deploy(math.max(0, math.min(game.rows - 1, math.floor(gy + 0.5))), sel)
    end
  end
end

-- ===== 绘制 =====
local function draw_sprite(tex, cx, top, w, h, flip, col)
  G.image_ex(tex, cx, top + h / 2, w, h, 0, flip and -1 or 1, 1, w / 2, h / 2, col)
end

local function animLen(list) return list and #list or 0 end

local function drawUnit(u)
  local x, y = sx(u.x, u.lane)
  local h = SPR_ROWS * cam.s                      -- 与 fit() 共用常量，别再写字面量
  local right = u.side == "right"
  local col = right and { 1, 0.74, 0.72, 1 } or { 1, 1, 1, 1 }
  if u._flash then col = { 1, 0.5, 0.5, 1 } end
  local list, fi
  local rate = (C.units[u.type] or {}).rate or 1

  if u._castUlt and NB.ult then
    local p = 1 - u._castUlt / ULT_DUR
    list = NB.ult; fi = math.min(#list, math.floor(p * #list) + 1)
  elseif NB.whirl and ((u._whirl and u._whirl > 0) or (u.attacking and u.type == "ogre")) then
    local p = (u._whirl and u._whirl > 0) and (1 - u._whirl / WHIRL_DUR) or math.max(0, 1 - (u.cd or 0) / rate)
    list = NB.whirl; fi = math.min(#list, math.floor(p * #list) + 1)
    local rot = p * 6.283 * 2
    -- 贴身刀光：两段弧绕单位转一圈（不画大环，别糊成一团）
    for k = 0, 1 do
      local a0 = rot + k * 3.1416
      G.arc(x, y - h * 0.5, h * 0.34, a0, a0 + 2.0, { 1, 1, 1, 0.7 * (1 - p) }, 5)
    end
    -- 脚下尘环
    local q = p
    G.ellipse(x, y, (0.5 + q * 0.5) * h * 0.42, (0.5 + q * 0.5) * h * 0.42 * FY,
              { 0.82, 0.92, 1, 0.45 * (1 - q) }, false, 4)
  elseif u.attacking and NB.attack then
    local p = math.max(0, math.min(1, 1 - (u.cd or 0) / rate))
    list = NB.attack; fi = math.min(#list, math.floor(p * #list) + 1)
    local dir = right and -1 or 1
    if p > 0.15 and p < 0.72 then
      G.arc(x + dir * 0.22 * h, y - h * 0.5, h * 0.34, -0.95 * dir, 0.75 * dir,
            { 1, 1, 1, 0.6 * (1 - math.abs(p - 0.42) / 0.3) }, 3)
    end
  else
    list = (u.moving and NB.walk) or NB.idle
    if list then
      local fps = u.moving and 10 or 8
      fi = math.floor(T * fps + u.x * 1.3 + u.lane * 0.7) % #list + 1
    end
  end

  local tex = list and fi and list[fi]
  if tex then
    draw_sprite(tex, x, y - h, h, h, right, col)      -- NB 帧近似方形
  else
    local t = SPR[u.type]
    if t then
      local hh = 1.35 * cam.s
      draw_sprite(t, x, y - hh, hh, hh, right, col)
    end
  end

  if u.hp < u.max then
    local bw = 32
    G.rect(x - bw / 2, y - 1.72 * cam.s, bw, 4, { 0, 0, 0, 0.2 }, true)
    local c = right and { 0.9, 0.28, 0.3, 1 } or { 0.24, 0.39, 0.87, 1 }
    G.rect(x - bw / 2, y - 1.72 * cam.s, bw * (u.hp / u.max), 4, c, true)
  end
end

local function drawJuice()
  for _, p in ipairs(PARTS) do
    local a = 1 - p.t / p.life
    G.rect(p.x - 3, p.y - 3, 6, 6, { p.col[1], p.col[2], p.col[3], a }, true)
  end
  for _, p in ipairs(POPS) do
    local a = math.max(0, 1 - p.t / 0.9)
    G.text(font, p.x - 8, p.y - p.t * 44 - 14, "-" .. p.val, 16, { 1, 0.28, 0.22, a })
  end
  if COMBO.n >= 2 and COMBO.x then
    G.text(font, COMBO.x - 8, COMBO.y - 2.6 * cam.s, "x" .. COMBO.n, 18, { 1, 0.85, 0.3, math.min(1, COMBO.t) })
  end
  if BANNER then
    local a = math.max(0, math.min(1, BANNER.t / 0.2) * math.min(1, (BANNER.life - BANNER.t) / 0.3))
    G.text(font, W / 2 - 50, H * 0.16, BANNER.text, 30, { 1, 1, 1, a })
  end
end

local function drawUlt()
  if not ULT_FX then return end
  local p = ULT_FX.t / ULT_FX.life
  local cx, cy, R = ULT_FX.x, ULT_FX.y, 9 * cam.s
  if p < 0.45 then
    local q = p / 0.45
    for k = 1, 4 do
      local a = 0.22 * (1 - k / 5) * q
      G.ellipse(cx, cy, (2.4 - k * 0.5) * cam.s * q, (2.4 - k * 0.5) * cam.s * q * FY,
                { 1, 0.82, 0.32, a }, true)
    end
    for k = 1, 6 do
      local ang = k / 6 * 6.283 + p * 6
      G.line(cx, cy - 2 * cam.s, cx + math.cos(ang) * 1.2 * cam.s * q,
             cy - 2 * cam.s + math.sin(ang) * 1.2 * cam.s * FY * q, { 1, 0.95, 0.7, q }, 3)
    end
  else
    local q = (p - 0.45) / 0.55
    G.ellipse(cx, cy, (0.3 + q) * R * 0.6, (0.3 + q) * R * 0.6 * FY, { 1, 0.85, 0.4, 0.35 * (1 - q) }, true)
    for k = 0, 2 do
      local rr = q + k * 0.22
      if rr <= 1.05 then
        G.ellipse(cx, cy, rr * R, rr * R * FY, { 1, 0.9, 0.5, 0.75 * (1 - rr) }, false, 10 * (1 - rr) + 2)
      end
    end
    for a = 0, 11 do
      local ang = a / 12 * 6.283
      G.line(cx + math.cos(ang) * 0.2 * R, cy + math.sin(ang) * 0.2 * R * FY,
             cx + math.cos(ang) * (0.4 + q) * R, cy + math.sin(ang) * (0.4 + q) * R * FY,
             { 1, 0.95, 0.6, 0.6 * (1 - q) }, 3)
    end
    for _, s in ipairs(ULT_FX.sparks) do
      local dd = q * s.s * R * 0.6
      G.circle(cx + s.dx * dd, cy + s.dy * dd, 3 * (1 - q) + 1, { 1, 0.8, 0.35, 0.9 * (1 - q) }, true)
    end
  end
end

local function draw()
  local shx, shy = 0, 0
  if SHAKE > 0 then shx = (rnd() * 2 - 1) * SHAKE; shy = (rnd() * 2 - 1) * SHAKE end
  if shx ~= 0 or shy ~= 0 then G.transform(shx, shy) end

  -- 地面（外向四周多铺 PAD 格，避免边角空白）
  local PAD = 5
  for c = -PAD, game.cols - 1 + PAD do
    for r = -PAD, game.rows - 1 + PAD do
      local inPlay = c >= 0 and c < game.cols and r >= 0 and r < game.rows
      local col
      if not inPlay then col = { 0.70, 0.77, 0.66, 1 }
      elseif (c + r) % 2 == 0 then col = { 0.84, 0.91, 0.79, 1 }
      else col = { 0.80, 0.87, 0.75, 1 } end
      local x0, y0 = sx(c, r)
      G.rect(x0, y0, cam.s, cam.s * FY, col, true)
    end
  end
  -- 网格线
  local gc = { 0.62, 0.67, 0.58, 1 }
  for c = 0, game.cols do
    local x1, y1 = sx(c, 0); local x2, y2 = sx(c, game.rows)
    G.line(x1, y1, x2, y2, gc, 1)
  end
  for r = 0, game.rows do
    local x1, y1 = sx(0, r); local x2, y2 = sx(game.cols, r)
    G.line(x1, y1, x2, y2, gc, 1)
  end

  -- 城堡
  for _, s in ipairs({ { true, "castle_blue" }, { false, "castle_red" } }) do
    local img = SPR[s[2]]
    if img then
      local bx = s[1] and -0.4 or game.cols - 0.6
      local X, Y = sx(bx, game.rows / 2)
      local hh = 3.0 * cam.s
      draw_sprite(img, X, Y - hh, hh * 0.8, hh, not s[1], { 1, 1, 1, 1 })
    end
  end

  -- 单位（painter's order：从远到近）
  local us = {}
  for _, u in ipairs(game.units) do us[#us + 1] = u end
  table.sort(us, function(a, b) return (a.x + a.lane) < (b.x + b.lane) end)
  for _, u in ipairs(us) do drawUnit(u) end

  drawJuice()
  drawUlt()

  if shx ~= 0 or shy ~= 0 then G.reset_transform() end

  if FLASH_T > 0 then
    G.rect(0, 0, W, H, { 1, 1, 0.92, FLASH_T / 0.3 * 0.7 }, true)
  end

  -- HUD
  -- HUD 底板（避免文字压在角色/地上看不清）
  G.rect(0, 0, W, 84, { 0.97, 0.97, 0.95, 0.82 }, true)
  G.line(0, 84, W, 84, { 0.78, 0.79, 0.76, 1 }, 2)
  G.text(font, 12, 30, string.format("资源 %.0f   波次 %d   我方 %d / 敌方 %d",
    game.resource, game.wave, game.bases.left.hp, game.bases.right.hp), 18, { 0.2, 0.2, 0.2, 1 })
  G.text(font, 12, 56, "1 剑士  2 弓手  3 法师  ·  点左半场布兵  ·  空格 大招  ·  W 旋斩  ·  R 重开",
    15, { 0.32, 0.32, 0.32, 1 })
  if game.over then
    G.text(font, 12, 90, game.winner == "left" and "我方胜利！" or "基地失守…", 22, { 0.75, 0.2, 0.2, 1 })
  end
end

-- ===== 启动 =====
G.on_frame(function(dt) update(dt) end)
G.on_draw(function() draw() end)

reset()

local function each(i)
  local n
  if capLeft > 0 then
    n = CAP_FRAMES - capLeft
    capLeft = capLeft - 1
    G.capture(CAP_DIR .. "/" .. capName .. string.format("_%03d.png", n))
  end
  if OUT and i == FRAMES then G.capture(OUT) end
  dumpState(i)
  if n then dumpStateAt(i, n) end
end

local nf = FRAMES > 0 and FRAMES or 100000000
local ran = G.run(nf, { dt = FIXED and DT or nil, each = each })
print(string.format("[godot main] frames=%d wave=%d 资源=%.0f 我方=%d 敌方=%d over=%s winner=%s units=%d",
  ran, game.wave, game.resource, game.bases.left.hp, game.bases.right.hp,
  tostring(game.over), tostring(game.winner), #game.units))
G.shutdown()
