-- game/godot/selftest.lua —— 渲染原语自检：矩形/线/圆/弧/菱形/贴图/中文
package.path = "game/godot/?.lua;" .. package.path
local G = require("godot")

local OUT = os.getenv("OUT") or (os.getenv("HOME") .. "/iso_gen/godot/selftest.png")

G.boot({width = 960, height = 540, title = "iso-godot selftest", bg = {0.94, 0.94, 0.92, 1}})

local ASSET = os.getenv("HOME") .. "/iso_flutter/game/love/assets/nb/"
local tex = G.load_texture(ASSET .. "knight_attack_0.png")
local font = G.load_font(os.getenv("HOME") .. "/.local/share/fonts/TsangerJinKai/TsangerJinKai02-W05.ttf")

local t = 0
G.on_frame(function(dt) t = t + dt end)

G.on_draw(function()
  -- 等距地面：菱形格子
  for gy = 0, 5 do
    for gx = 0, 9 do
      local cx = 90 + (gx - gy) * 44 + 400
      local cy = 120 + (gx + gy) * 26
      local shade = (gx + gy) % 2 == 0 and {0.86, 0.87, 0.84, 1} or {0.92, 0.93, 0.90, 1}
      G.diamond(cx, cy, 88, 52, shade, true)
      G.diamond(cx, cy, 88, 52, {0.72, 0.74, 0.70, 1}, false, 1)
    end
  end
  -- 矩形 / 线 / 圆 / 弧
  G.rect(40, 40, 160, 90, {0.95, 0.55, 0.35, 1}, true)
  G.rect(40, 40, 160, 90, {0.35, 0.30, 0.28, 1}, false, 2)
  G.line(40, 160, 220, 160, {0.30, 0.45, 0.85, 1}, 3)
  G.circle(720, 90, 42, {0.35, 0.72, 0.52, 1}, true)
  G.arc(720, 90, 56, -1.0, 1.6, {0.15, 0.45, 0.30, 1}, 4)
  -- 贴图（原尺寸 + 缩放）
  G.image(tex, 300, 380, 128, 128)
  G.image(tex, 460, 380, 96, 96, {1, 1, 1, 0.55})
  -- 中文
  G.text(font, 40, 230, "等距对推 · Godot 纯 Lua 渲染", 22, {0.15, 0.15, 0.15, 1})
  G.text(font, 40, 268, string.format("frame t=%.2fs  文字/菱形/贴图 OK", t), 16, {0.35, 0.35, 0.35, 1})
end)

G.run(6)
os.execute("mkdir -p " .. (OUT:match("^(.*)/[^/]+$") or "."))
G.capture(OUT)
print("[selftest] 截图 → " .. OUT)
G.shutdown()
