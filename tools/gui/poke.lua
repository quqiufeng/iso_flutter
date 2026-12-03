-- poke.lua —— 「自己点」：libxdo.so.3 + libXtst（本仓 vendored 的 xdo.lua，FFI 直调）。
-- 由 bin/poke.sh 用 luajit 拉起；本仓独立发展，不依赖 lite 的安装路径。
package.path = (arg[0]:match("^(.*)/[^/]+$") or ".") .. "/?.lua;" .. package.path
local Xdo = require("xdo")

local cmd = (arg[1] or "list"):lower()
local x = Xdo.new()
if not x then print("xdo_new 失败（缺 libxdo3？）") os.exit(1) end

local function width(s) local w = 0 for _ in s:gmatch("[^\128-\191]") do w = w + 1 end return w end
local function list()
  print(("%-10s %-28s %-16s %-8s %-6s %s"):format("id", "name", "class", "pid", "vis", "z"))
  local act = x:active()
  for i, w in ipairs(x:windows()) do
    local cls = (w.class or ""):sub(1, 16)
    print(("%-10d %-28s %-16s %-8s %-6s %d%s"):format(
      w.id, (w.name or ""):sub(1, 28), cls, tostring(w.pid or "-"),
      tostring(w.viewable), i, w.id == act and "  <-ACTIVE" or ""))
  end
end
-- 定位：唯一命中才返回，多命中要求显式 --pick N（和 lite 自带 see.lua 同语义）
local function locate(spec)
  local q = { class = spec, viewable = true }
  local w = x:resolve(q)
  if not w then
    local hit = x:resolve({ class = spec })
    if type(hit) == "table" then
      io.stderr:write("多命中，请加 --pick：\n")
      for i, h in ipairs(hit) do
        io.stderr:write(("  --pick %d  %d %s\n"):format(i, h.id, h.name or ""))
      end
      os.exit(2)
    end
    io.stderr:write("找不到 class 含 '" .. spec .. "' 的可见窗口\n") os.exit(2)
  end
  return w
end
local function ensure(w)
  local top, cov = x:is_top(w.id), x:covered_ratio(w.id)
  if not top then x:activate(w.id) end
  return top, cov
end

if cmd == "list" then list()
elseif cmd == "info" then
  local w = locate(arg[2])
  local g = x:geometry(w.id)
  print(("id=%d class=%s name=%s pid=%s"):format(w.id, tostring(w.class), tostring(x:name(w.id)), tostring(w.pid)))
  print(("geom x=%d y=%d w=%d h=%d"):format(g.x or 0, g.y or 0, g.width or 0, g.height or 0))
  print(("is_top=%s covered=%.2f active=%s"):format(tostring(x:is_top(w.id)), x:covered_ratio(w.id), tostring(x:active() == w.id)))
elseif cmd == "click" then
  local w = locate(arg[2])
  local px, py = assert(tonumber(arg[3]), "缺 x"), assert(tonumber(arg[4]), "缺 y")
  local btn = tonumber(arg[5]) or 1
  local top, cov = ensure(w)
  local ok = x:click(w.id, px, py, btn)
  print(("click(%d,%d btn=%d)=%s  [is_top=%s covered=%.2f]"):format(px, py, btn, tostring(ok), tostring(top), cov))
elseif cmd == "key" then
  local w = locate(arg[2]); ensure(w)
  print("key " .. arg[3] .. " = " .. tostring(x:key(w.id, arg[3])))
elseif cmd == "type" then
  local w = locate(arg[2]); ensure(w)
  print("type = " .. tostring(x:type(w.id, arg[3])))
else
  print("用法: poke.lua list|info|click|key|type ...") os.exit(1)
end
