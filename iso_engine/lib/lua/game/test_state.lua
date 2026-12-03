-- test_state.lua —— 渲染侧状态 JSON 的不变式检查（两个引擎产出同一形状，共用这一个检查器）
-- 用法：luajit test_state.lua <state.json> [期望引擎 love|godot]
-- 退出码 0=全部成立，1=有违反
--
-- 为什么不用 bash 逐个字段比：这里要表达的是**关系**（hp<=max、lane 在棋盘内、
-- 屏幕坐标在画布内），不是单个数字；写成不变式才对引擎版本无关。
package.path = (arg[0]:gsub("[^/]*$", "")) .. "?.lua;" .. package.path

local path, wantEngine = arg[1], arg[2]
if not path then print("用法: luajit test_state.lua <state.json> [engine]"); os.exit(2) end

local okc, cjson = pcall(require, "cjson")
if not okc then print("缺少 cjson"); os.exit(2) end

local f = assert(io.open(path, "r"), "读不到 " .. path)
local raw = f:read("*a"); f:close()
if raw == "" then print("  \27[31m✗\27[0m 状态文件为空（渲染侧没写出来）"); os.exit(1) end

local okd, s = pcall(cjson.decode, raw)
if not okd then print("  \27[31m✗\27[0m 状态不是合法 JSON: " .. tostring(s)); os.exit(1) end

local pass, fail = 0, 0
local function ok(name, cond, detail)
  if cond then
    pass = pass + 1
  else
    fail = fail + 1
    print(string.format("  \27[31m✗\27[0m %s  %s", name, detail or ""))
  end
end
local function num(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

ok("engine 字段存在", s.engine ~= nil, tostring(s.engine))
if wantEngine then
  ok("engine == " .. wantEngine, s.engine == wantEngine, "实际 " .. tostring(s.engine))
end
ok("frame 是数值", num(s.frame), tostring(s.frame))

-- 相机：s 必须为正，ox/oy 有限（相机归零/NaN 是画不出东西的头号原因）
ok("cam 存在", type(s.cam) == "table")
ok("cam.s > 0", num(s.cam and s.cam.s) and s.cam.s > 0, tostring(s.cam and s.cam.s))
ok("cam.ox/oy 有限", num(s.cam and s.cam.ox) and num(s.cam and s.cam.oy),
  tostring(s.cam and s.cam.ox) .. "," .. tostring(s.cam and s.cam.oy))

-- 棋盘
ok("board.rows/cols > 0", num(s.board and s.board.rows) and s.board.rows > 0
  and num(s.board and s.board.cols) and s.board.cols > 0)

-- 资源 / 波次 / 基地（负数基本等于"记分逻辑写反了"）
ok("resource >= 0", num(s.resource) and s.resource >= 0, tostring(s.resource))
-- wave=0 是合法的：第一波要等 spawnTimer 到点才 +1（别把"还没开始"当错误）
ok("wave >= 0", num(s.wave) and s.wave >= 0, tostring(s.wave))
ok("bases 存在", type(s.bases) == "table")
ok("base hp 非负", num(s.bases and s.bases.left) and s.bases.left >= 0
  and num(s.bases and s.bases.right) and s.bases.right >= 0,
  tostring(s.bases and s.bases.left) .. "/" .. tostring(s.bases and s.bases.right))

ok("over 是布尔", type(s.over) == "boolean", tostring(s.over))

-- 资源加载：贴图=0 时单位会"静默不画"，而坐标/血量全对（ISO_ROOT 丢失就是这么炸的）。
-- 这条就是那类 bug 的探针——它不看画面，只看"该加载的东西加载了几个"。
ok("贴图已加载（sprites >= 8）", num(s.sprites) and s.sprites >= 8, tostring(s.sprites))
if s.engine == "godot" then
  ok("动画帧已加载（nbframes >= 8）", num(s.nbframes) and s.nbframes >= 8, tostring(s.nbframes))
end

-- 单位：逐条检查关系，任一不成立就点名第几个
ok("units 是数组", type(s.units) == "table")
ok("units 非空（AUTO 已布兵）", type(s.units) == "table" and #s.units > 0, "#=" .. tostring(type(s.units) == "table" and #s.units or "nil"))
local rows = s.board and s.board.rows or 0
local badHp, badLane, badSide, badScreen = 0, 0, 0, 0
for i, u in ipairs(s.units or {}) do
  if not (num(u.hp) and num(u.max) and u.hp >= 0 and u.hp <= u.max) then badHp = i end
  if not (num(u.lane) and u.lane >= 0 and (rows == 0 or u.lane <= rows - 1)) then badLane = i end
  if u.side ~= "left" and u.side ~= "right" then badSide = i end
  -- 屏幕坐标必须是有限值（NaN 会让"能不能看见"变成玄学）
  if not (num(u.sx) and num(u.sy)) then badScreen = i end
end
ok("单位 hp 在 [0,max] 内", badHp == 0, badHp ~= 0 and ("第 " .. badHp .. " 个: " .. tostring(s.units[badHp].hp) .. "/" .. tostring(s.units[badHp].max)) or "")
ok("单位 lane 在棋盘内", badLane == 0, badLane ~= 0 and ("第 " .. badLane .. " 个 lane=" .. tostring(s.units[badLane].lane)) or "")
ok("单位 side 合法", badSide == 0, badSide ~= 0 and ("第 " .. badSide .. " 个 side=" .. tostring(s.units[badSide].side)) or "")
ok("单位屏幕坐标有限", badScreen == 0, badScreen ~= 0 and ("第 " .. badScreen .. " 个") or "")

-- 构图：角色贴图从脚底往上长 sprRows*cam.s，最上排不能压 HUD 白条、不能出画布。
-- 这是"数值全对但画面难看/被裁"的唯一数值探针：贴图顶 = sy - sprRows*cam.s。
local geom = s.geom
if type(geom) == "table" and num(geom.hudH) and num(geom.sprRows) and num(s.cam and s.cam.s) then
  local sprH = geom.sprRows * s.cam.s
  local top, bot, topX, botX = math.huge, -math.huge, math.huge, -math.huge
  local nUnder, nOffX, nOffY = 0, 0, 0
  for _, u in ipairs(s.units or {}) do
    if num(u.sy) and num(u.sx) then
      local t = u.sy - sprH
      if t < geom.hudH - 0.5 then nUnder = nUnder + 1 end
      if u.sx < 0 or (geom.canvas and u.sx > geom.canvas.w) then nOffX = nOffX + 1 end
      if u.sy > (geom.canvas and geom.canvas.h or math.huge) then nOffY = nOffY + 1 end
      if t < top then top = t end
      if u.sy > bot then bot = u.sy end
      if u.sx < topX then topX = u.sx end
      if u.sx > botX then botX = u.sx end
    end
  end
  ok("角色贴图不压 HUD（顶 >= hudH）", nUnder == 0,
    string.format("有 %d 个单位顶到 HUD 里：最高顶=%.1f < hudH=%d（sprH=%.1f, sy_min=%.1f）",
      nUnder, top, geom.hudH, sprH, top + sprH))
  ok("角色横向不出画布", nOffX == 0, "有 " .. nOffX .. " 个单位 x 出界")
  ok("角色纵向不出底部画布", nOffY == 0, "有 " .. nOffY .. " 个单位脚底超出画布高")
  -- 反向：不能"缩得太小/偏到一边"。注意要量**棋盘**跨度，不能量单位跨度
  -- （AUTO 只在 lane 0..3 布兵，单位跨度天然只有棋盘一半，量它会误报）。
  if type(geom.canvas) == "table" and num(geom.canvas.h) and rows > 0 then
    local boardTop = s.cam.oy - sprH
    local boardBot = s.cam.oy + rows * 0.78 * s.cam.s
    local avail = geom.canvas.h - geom.hudH
    ok("棋盘纵向铺满可用带 (>85%)", (boardBot - boardTop) / avail > 0.85,
      string.format("实际 %.0f%%（棋盘 %.0f..%.0f，可用带 %d..%d）",
        100 * (boardBot - boardTop) / avail, boardTop, boardBot, geom.hudH, geom.canvas.h))
    ok("棋盘不出底部画布", boardBot <= geom.canvas.h + 0.5,
      string.format("棋盘底 %.1f > 画布高 %d", boardBot, geom.canvas.h))
  end
else
  ok("geom 已上报（构图可断言）", false, "缺少 geom{hudH,sprRows,canvas}")
end

-- 特效计数：粒子/飘字不能是负数，也不该无限增长（泄漏）
ok("nparts >= 0", num(s.nparts) and s.nparts >= 0, tostring(s.nparts))
ok("npops >= 0", num(s.npops) and s.npops >= 0, tostring(s.npops))
ok("粒子未泄漏 (<2000)", num(s.nparts) and s.nparts < 2000, tostring(s.nparts))

if fail == 0 then
  print(string.format("  \27[32m✓\27[0m 状态不变式全部成立（%d 项，units=%d）", pass, #(s.units or {})))
  os.exit(0)
end
print(string.format("  \27[31m✗\27[0m 状态不变式违反 %d 项（通过 %d）", fail, pass))
os.exit(1)
