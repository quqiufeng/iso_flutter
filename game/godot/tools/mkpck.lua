-- game/godot/tools/mkpck.lua —— 把一组文件打成一个 Godot pck（V3 格式，未加密）
-- 用途：libgodot 嵌入模式下引擎必须能读到 res://project.godot，否则 Main::setup 直接失败。
--       我们的逻辑全在 Lua，所以只要把「空项目」的 project.godot 打进去即可（无 GDScript）。
-- 用法: luajit mkpck.lua <输出.pck> <根目录> <相对路径> [更多相对路径...]
local out, root = arg[1], arg[2]
if not out or not root then error("用法: mkpck.lua <输出.pck> <根目录> <相对路径...>") end

local function u32(n)
  return string.char(n % 256, math.floor(n / 256) % 256,
                     math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256)
end
local function u64(n) return u32(n % 4294967296) .. u32(math.floor(n / 4294967296)) end
local function readfile(p)
  local f = assert(io.open(p, "rb"), "读不到 " .. p)
  local d = f:read("*a"); f:close(); return d
end

local files = {}
for i = 3, #arg do
  local rel = arg[i]
  files[#files + 1] = { path = rel, data = readfile(root .. "/" .. rel) }
end
if #files == 0 then
  files[1] = { path = "project.godot", data = readfile(root .. "/project.godot") }
end

local MAGIC, VERSION = 0x43504447, 3
local HEADER = 4 + 4 + 4 + 4 + 4 + 4 + 8 + 8   -- magic..dir_offset = 40 字节
local data_base = HEADER
local blobs, ofs = {}, 0
for _, f in ipairs(files) do
  f.ofs = ofs
  f.size = #f.data
  blobs[#blobs + 1] = f.data
  ofs = ofs + f.size
end
local dir_offset = data_base + ofs

local s = {}
local function put(x) s[#s + 1] = x end
put(u32(MAGIC)); put(u32(VERSION))
put(u32(4)); put(u32(7)); put(u32(2))     -- 4.7.2
put(u32(0))                               -- flags
put(u64(data_base))                       -- file_base（+pck_start_pos=0）
put(u64(dir_offset))                      -- dir_offset
for _, d in ipairs(blobs) do put(d) end   -- 数据区
put(u32(#files))                          -- 目录
for _, f in ipairs(files) do
  put(u32(#f.path)); put(f.path)          -- 路径（不补零，读端按长度取）
  put(u64(f.ofs)); put(u64(f.size))
  put(string.rep("\0", 16))               -- md5 全零（引擎不校验）
  put(u32(0))                             -- entry flags
end

local f = assert(io.open(out, "wb"))
f:write(table.concat(s)); f:close()
print(("pck 已生成: %s（%d 个文件，%d 字节）"):format(out, #files, #table.concat(s)))
