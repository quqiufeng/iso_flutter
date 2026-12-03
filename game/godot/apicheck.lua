-- game/godot/apicheck.lua —— Godot API 存在性门禁（跑真引擎、起窗口、两帧内退）
--
-- 为什么要有这一层：抓图门禁只走「无头连拍」这一条路径，没走到的分支里写错 API
-- 也照样全绿（`Input.get_mouse_position` 就是这么混进来的：4.x 把它删了，只有真点一下鼠标才会崩）。
-- 这里做三件事，都不依赖"运气好走到那段代码"：
--   1) 静态扫源码：把 godot.lua 里所有字面量 (Class, method) 捞出来；
--   2) 逐个问引擎 ClassDB::get_method：**存在性**（改名/删方法立刻红）；
--   3) **实调**一遍输入原语 + 绘制原语：**签名/参数个数**不对立刻红。
--
-- 用法：LIBGODOT=<so> ISO_ROOT=$PWD xvfb-run -a luajit game/godot/apicheck.lua
-- 退出码：0=全通过；1=有缺失/实调失败（bin/test.sh 直接看这个码）
package.path = "game/godot/?.lua;iso_engine/lib/lua/game/?.lua;iso_engine/lib/lua/?.lua;" .. package.path

local ROOT = os.getenv("ISO_ROOT") or "."
local W = tonumber(os.getenv("ISO_W") or "320")
local H = tonumber(os.getenv("ISO_H") or "200")

-- ── 1) 扫源码（必须在 G.boot 之前：引擎启动会切 cwd，相对路径就废了）────────
local function scan(path)
  local f = io.open(ROOT .. "/" .. path, "rb")
  if not f then return nil end
  local src = f:read("*a"); f:close()
  local out, seen = {}, {}
  local function add(cls, m)
    local k = cls .. "." .. m
    if not seen[k] then seen[k] = true; out[#out + 1] = { cls = cls, m = m, k = k } end
  end
  -- mcall(<obj>, "Class", "method" ...)：类名首字母大写，方法名小写开头
  for cls, m in src:gmatch("mcall%(%s*[^,]-,%s*\"([%a_][%w_]*)\"%s*,%s*\"([%a_][%w_]*)\"") do add(cls, m) end
  -- C(<col>, "Class", "method" ...)：绘制原语的派发写法
  for cls, m in src:gmatch("%f[%w_]C%(%s*[^,]-,%s*\"([%a_][%w_]*)\"%s*,%s*\"([%a_][%w_]*)\"") do add(cls, m) end
  return out
end

local sites, seen = {}, {}
local SRC = { "game/godot/godot.lua", "game/godot/main.lua" }
for _, p in ipairs(SRC) do
  local got = scan(p)
  if not got then
    print("apicheck: 读不到 " .. p .. "（ISO_ROOT=" .. ROOT .. " 对吗？）")
    os.exit(1)
  end
  for _, e in ipairs(got) do
    if not seen[e.k] then seen[e.k] = true; sites[#sites + 1] = e end
  end
end
print(string.format("[apicheck] 源码里出现 %d 个 Class.method", #sites))

-- ── 起真引擎 ────────────────────────────────────────────────────────────────
local G = require("godot")
G.boot({ width = W, height = H, title = "apicheck", bg = { 0, 0, 0, 1 } })

local bad, fail = {}, 0
local function fail_(msg) fail = fail + 1; bad[#bad + 1] = msg; print("  ✗ " .. msg) end

-- ── 2) 存在性：逐个问 ClassDB ───────────────────────────────────────────────
local missing = 0
for _, e in ipairs(sites) do
  if not G.has_method(e.cls, e.m) then
    missing = missing + 1
    fail_(("引擎里没有这个方法: %s（源码里有调用 → 改名/删除/拼错）"):format(e.k))
  end
end
print(string.format("[apicheck] 存在性：%d/%d 通过%s", #sites - missing, #sites, missing == 0 and "" or ("，缺 " .. missing .. " 个")))

-- ── 3) 实调：输入原语（盲区重灾区）───────────────────────────────────────────
-- 这些函数平时只有「真动鼠标/真按键」才会被调用，抓图门禁永远走不到。
local function try(label, fn, check)
  local ok, a, b = pcall(fn)
  if not ok then fail_(("%s 实调崩了: %s"):format(label, tostring(a))) return end
  if check and not check(a, b) then fail_(("%s 返回值不对: %s %s"):format(label, tostring(a), tostring(b))) end
end
try("G.mouse_pos()", G.mouse_pos, function(x, y) return type(x) == "number" and type(y) == "number" end)
try("G.mouse_down(1)", G.mouse_down, function(v) return type(v) == "boolean" end)
try("G.mouse_clicked(1)", function() return G.mouse_clicked(1) end, function(v) return type(v) == "boolean" end)
try("G.key_down('space')", function() return G.key_down("space") end, function(v) return type(v) == "boolean" end)
try("G.key_pressed('space')", function() return G.key_pressed("space") end, function(v) return type(v) == "boolean" end)
try("G.mouse_pos() 二次（缓存/绑定的重复路径）", G.mouse_pos, function(x) return type(x) == "number" end)
print("[apicheck] 输入原语：实调完毕")

-- 绘制原语实调：在真 draw 回调里画一遍（参数个数/类型不对会在此暴露）
local drew = 0
G.on_draw(function()
  if drew > 0 then return end
  drew = drew + 1
  local c, c2 = { 0.2, 0.2, 0.2, 1 }, { 0.5, 0.5, 0.5, 1 }
  local probes = {
    { "G.rect", function() G.rect(0, 0, 10, 10, c) end },
    { "G.line", function() G.line(0, 0, 10, 10, c, 1) end },
    { "G.circle", function() G.circle(5, 5, 3, c) end },
    { "G.arc", function() G.arc(5, 5, 3, 0, 1, c) end },
    { "G.ellipse", function() G.ellipse(5, 5, 4, 2, c2) end },
    { "G.diamond", function() G.diamond(5, 5, 4, 4, c2) end },
    { "G.quad", function() G.quad(5, 5, 1, 1, 1, 1, c2) end },
    { "G.transform/reset_transform", function() G.transform(1, 0, 0, 1, 0, 0); G.reset_transform() end },
  }
  for _, p in ipairs(probes) do
    local ok, err = pcall(p[2])
    if not ok then fail_(("%s 实调崩了: %s"):format(p[1], tostring(err))) end
  end
end)
G.on_frame(function() end)
G.frame(1 / 60)
G.frame(1 / 60)
print(string.format("[apicheck] 绘制原语：%s", fail == 0 and "实调完毕" or "有失败"))

G.shutdown()
if fail == 0 then
  print(string.format("API 门禁通过：%d 个 Class.method 全部存在，输入/绘制原语实调通过", #sites))
  os.exit(0)
end
print(string.format("API 门禁失败：%d 项（详见上面 ✗）", fail))
os.exit(1)
