-- look.lua —— 「自己看」：定位 → 激活 → 截图 →（可选）缩到 ~1280 宽。
-- 全部走本仓 vendored 的 FFI 实现（x11.lua + lib/liblite_capture.so），
-- 不调 import / wmctrl / xdotool，也不依赖 lite 装在哪。
--
-- 用法:
--   luajit tools/gui/look.lua --list
--   luajit tools/gui/look.lua --class love-11.5 --width 1280
--   luajit tools/gui/look.lua --name "iso battle"
--   luajit tools/gui/look.lua --pid 86055 | --active | --full
--   加 --pick N 显式选第 N 个候选（同名/同 class 多窗口时）
-- 输出最后一行是 PNG 绝对路径（可直接喂 read）。
package.path = (arg[0]:match("^(.*)/[^/]+$") or ".") .. "/?.lua;" .. package.path

local x11 = require("x11")
local Scale = require("scale")
local Xdo = require("xdo")

local opt = {}
do
  local i = 1
  while i <= #arg do
    local a = arg[i]
    local key = a:match("^%-%-?(.+)$")
    if key == "list" or key == "full" or key == "active" then
      opt[key] = true; i = i + 1
    elseif a:sub(1, 2) == "--" then
      local v = arg[i + 1]
      if v == nil then io.stderr:write("缺 --" .. key .. " 的值\n") os.exit(2) end
      opt[key] = v; i = i + 2
    else
      opt.name = a; i = i + 1
    end
  end
end

local function shot_dir()
  local d = os.getenv("LOOK_DIR") or os.getenv("LITE_SHOT_DIR")
  if not d or d == "" then
    d = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "") .. "/iso-shot"
  end
  os.execute("mkdir -p '" .. d:gsub("'", "'\\''") .. "' 2>/dev/null")
  return d
end

local function png_width(p)
  local f = io.open(p, "rb")
  if not f then return nil end
  local hdr = f:read(24); f:close()
  if not hdr or #hdr < 24 or hdr:sub(2, 4) ~= "PNG" then return nil end
  local b1, b2, b3, b4 = hdr:byte(17, 20)
  return ((b1 * 256 + b2) * 256 + b3) * 256 + b4
end

-- 清单：先看清有哪些窗口再动手
if opt.list then
  local act = x11.display():active()
  print(("%-10s %-28s %-16s %-8s %-5s %s"):format("id", "name", "class", "pid", "view", "z"))
  for _, w in ipairs(x11.windows()) do
    print(("%-10s %-28s %-16s %-8s %-5s %d%s"):format(
      (tostring(w.id):gsub("ULL", "")), (w.name or "?"):sub(1, 28),
      tostring(w.class), tostring(w.pid), tostring(w.viewable), w.z,
      (w.id == act) and "  <-ACTIVE" or ""))
  end
  os.exit(0)
end

local shot
if opt.full then
  local ok, path = x11.capture_screen()
  if not ok then io.stderr:write("截屏失败: " .. tostring(path) .. "\n") os.exit(1) end
  shot = path
else
  local query = {
    class = opt.class, name = opt.name, id = opt.id,
    pid = opt.pid and tonumber(opt.pid) or nil,
    active = opt.active or nil,
    viewable = (opt.viewable ~= "0") or nil,
    exact = (opt.exact == "1") or nil,
  }
  if not (query.class or query.name or query.pid or query.id or query.active) then
    io.stderr:write("需要 --class / --name / --pid / --active / --full 之一（--list 看清单）\n")
    os.exit(2)
  end
  local w, cand = x11.resolve(query)
  if not w and opt.pick and cand and cand[#cand] then
    w = cand[tonumber(opt.pick) or 1]
  end
  if not w then
    io.stderr:write(("定位失败：%d 个候选\n"):format(#(cand or {})))
    for _, c in ipairs(cand or {}) do
      io.stderr:write(("  %-10s %-28s class=%s pid=%s\n"):format(
        (tostring(c.id):gsub("ULL", "")), (c.name or "?"):sub(1, 28),
        tostring(c.class), tostring(c.pid)))
    end
    io.stderr:write("收紧条件（--pid / --exact 1）或 --pick N\n")
    os.exit(1)
  end
  -- 遮挡判定用 xdo（x11.resolve 只给几何，不给层序/覆盖比例）
  local xd = Xdo.new()
  local top, cov = nil, nil
  if xd then top, cov = xd:is_top(w.id), xd:covered_ratio(w.id) end
  io.stderr:write(("locate: %s  %s  class=%s pid=%s  geom=%d,%d %dx%d  is_top=%s covered=%s\n"):format(
    (tostring(w.id):gsub("ULL", "")), (w.name or ""):sub(1, 40), tostring(w.class),
    tostring(w.pid), w.x or 0, w.y or 0, w.w or 0, w.h or 0, tostring(top), tostring(cov)))
  if top == false then w:activate(); w:raise() end
  local ok, path = w:capture()
  if not ok then io.stderr:write("截图失败: " .. tostring(path) .. "\n") os.exit(1) end
  shot = path
end

-- 只缩不放：原图已经够小就原样读，放大既糊又费 token
local width = tonumber(opt.width) or 1280
local ow = png_width(shot)
if width > 0 and ow and ow > width and Scale then
  local base = shot:match("([^/]+)%.png$") or "shot"
  local out = shot_dir() .. "/" .. base .. "-" .. width .. ".png"
  local r = Scale.png(shot, out, width)
  if r then shot = r else io.stderr:write("缩放跳过: " .. tostring(r) .. "\n") end
end
if os.getenv("LOOK_COPY") then
  os.execute("cp -f '" .. shot:gsub("'", "'\\''") .. "' '" .. os.getenv("LOOK_COPY"):gsub("'", "'\\''") .. "'")
end
print(shot)
