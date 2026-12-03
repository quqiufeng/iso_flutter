-- game/godot/godot.lua
-- 纯 LuaJIT FFI 驱动 Godot 4.7（libgodot.so）：没有 GDScript，没有中间层，
-- 场景、绘制、信号回调、截图全部在 Lua 里直接调引擎 C++ 方法。
--
-- 原理（已实测）：
--   · libgodot.so 导出了 C++ 符号 ClassDB::get_method(类名, 方法名)
--     → Lua 侧按「名字」就能拿到 MethodBind，不需要预先算 compatibility hash；
--   · classdb_construct_object2 → 在 Lua 里 new 出 Node2D 等引擎类；
--   · callable_custom_create2 → 把 Lua 闭包做成 Godot Callable，
--     挂到 CanvasItem 的 "draw" 信号上，就是帧绘制回调（即 _draw）。
local ffi = require("ffi")

ffi.cdef[[
typedef char GDExtensionBool;
typedef void* GDExtensionObjectPtr;
typedef void* GDExtensionClassLibraryPtr;
typedef void* (*GetProcAddressFn)(const char *name);
typedef void (*InitLevelCb)(void *ud, int32_t level);
typedef void (*DeinitLevelCb)(void *ud, int32_t level);
typedef struct {
  int32_t minimum_initialization_level; void *userdata;
  InitLevelCb initialize; DeinitLevelCb deinitialize;
} GDExtensionInitialization;
typedef GDExtensionBool (*InitFn)(GetProcAddressFn, GDExtensionClassLibraryPtr, GDExtensionInitialization *);
typedef struct { int32_t error; int32_t argument; int32_t expected; } CallError;
typedef void (*CallableCustomCall)(void *ud, const void *const *args, int64_t argc, void *r_ret, CallError *r_err);
typedef struct {
  void *callable_userdata; void *token; uint64_t object_id;
  void *call_func; void *is_valid_func; void *free_func; void *hash_func;
  void *equal_func; void *less_than_func; void *to_string_func; void *get_argument_count_func;
} CallableCustomInfo2;

void* dlopen(const char* file, int mode);
void* dlsym(void* handle, const char* name);
GDExtensionObjectPtr libgodot_create_godot_instance(int argc, char *argv[], InitFn f);
void libgodot_destroy_godot_instance(GDExtensionObjectPtr inst);
]]

local G = {}

-- ── 变体类型 id ────────────────────────────────────────────
local T_NIL, T_BOOL, T_INT, T_FLOAT, T_STRING = 0, 1, 2, 3, 4
local T_VEC2, T_VEC2I, T_RECT2 = 5, 6, 7
local T_TRANSFORM2D = 11
local T_COLOR, T_SNAME, T_OBJECT, T_CALLABLE = 20, 21, 24, 25

-- ── 内部状态 ───────────────────────────────────────────────
local inst, tree, root, canvas
local gi_start, gi_iter   -- GodotInstance::start / ::iteration（dlsym）
local ifn = {}      -- 接口函数（cast 后）
local binds = {}    -- MethodBind 缓存
local vfrom, vto    -- 变体类型构造/读取函数指针
local s_ctor, s_dtor
local VNIL = ffi.new("uint8_t[32]")

local function find_sym(handle, names, what)
  for _, n in ipairs(names) do
    local p = ffi.C.dlsym(handle, n)
    if p ~= nil then return p end
  end
  error("缺少符号: " .. what)
end

-- ── 变体构造（返回值由调用者 destroy）────────────────────────
local function v_new(t, src)
  local b = ffi.new("uint8_t[32]")
  if src then vfrom[t](b, src) else ifn.variant_new_nil(b) end
  return b
end
local function v_bool(x)  return v_new(T_BOOL,  ffi.new("uint8_t[1]", x and 1 or 0)) end
local function v_int(x)   return v_new(T_INT,   ffi.new("int64_t[1]", x)) end
local function v_float(x) return v_new(T_FLOAT, ffi.new("double[1]", x)) end
local function v_vec2(x, y)  return v_new(T_VEC2,  ffi.new("float[2]", x, y)) end
local function v_vec2i(x, y) return v_new(T_VEC2I, ffi.new("int32_t[2]", x, y)) end
local function v_rect2(x, y, w, h) return v_new(T_RECT2, ffi.new("float[4]", x, y, w, h)) end
local function v_color(c)
  c = c or {1, 1, 1, 1}
  return v_new(T_COLOR, ffi.new("float[4]", c[1] or 1, c[2] or 1, c[3] or 1, c[4] or 1))
end
local function v_str(s)
  local buf = ffi.new("uint8_t[8]")
  s_ctor(buf, s)
  return v_new(T_STRING, buf), buf
end
local function v_sname(s)
  local buf = ffi.new("uint8_t[8]")
  ifn.sn_new(buf, s)
  return v_new(T_SNAME, buf)
end
-- Transform2D 内存布局：columns[0]=x 轴、columns[1]=y 轴、columns[2]=原点，即 float[6]
--   { ax_x, ax_y, ay_x, ay_y, ox, oy }
local function v_transform(ax_x, ax_y, ay_x, ay_y, ox, oy)
  return v_new(T_TRANSFORM2D, ffi.new("float[6]", ax_x, ax_y, ay_x, ay_y, ox, oy))
end
local function v_obj(o) return v_new(T_OBJECT, ffi.new("const void*[1]", o)) end
local function v_destroy(v) ifn.variant_destroy(v) end
local function as_int(v)  local o = ffi.new("int64_t[1]"); vto[T_INT](o, v);  return o[0] end
local function as_bool(v) local o = ffi.new("uint8_t[1]"); vto[T_BOOL](o, v); return o[0] ~= 0 end
local function as_obj(v)  local o = ffi.new("void*[1]");    vto[T_OBJECT](o, v); return o[0] end
local function as_vec2(v) local o = ffi.new("float[2]");    vto[T_VEC2](o, v);   return o[0], o[1] end
local function as_color(v) local o = ffi.new("float[4]");   vto[T_COLOR](o, v);  return o[0], o[1], o[2], o[3] end

-- ── 方法调用 ───────────────────────────────────────────────
local function bind(cls, method)
  local k = cls .. "." .. method
  local mb = binds[k]
  if mb then return mb end
  mb = G.get_method(G.sn(cls), G.sn(method))
  if mb == nil then error(("没有这个方法: %s.%s"):format(cls, method)) end
  binds[k] = mb
  return mb
end

-- 保活表：Godot 的 Ref<> 对象生命周期绑在「持有它的变体」上，
-- 读完指针就把变体销毁 = 对象被释放（会得到 dangling/null）。keep=true 时留下变体。
local keepalive, keep_seq = {}, 0
-- 给「自己 new 出来的 RefCounted」（如 FontFile）挂一个保活变体，
-- 否则下一次 Variant 释放就把它析构了（表现为 rp_font is null）
function G.keep(o)
  if o == nil then return o end
  keep_seq = keep_seq + 1
  keepalive[keep_seq] = v_obj(o)
  return o
end

function G.unkeep(tok)
  local v = keepalive[tok]
  if v then keepalive[tok] = nil; v_destroy(v) end
end

-- 调方法；args 是变体数组（调完自动 destroy）；want=读取返回值类型
local function mcall(obj, cls, method, args, want, keep)
  local n = args and #args or 0
  local av = nil
  if n > 0 then
    av = ffi.new("const void*[?]", n)
    for i = 1, n do av[i - 1] = args[i] end
  end
  local ret = ffi.new("uint8_t[32]")
  local cerr = ffi.new("CallError")
  ifn.variant_new_nil(ret)
  ifn.mb_call(bind(cls, method), obj, av, n, ret, cerr)
  if n > 0 then for i = 1, n do v_destroy(args[i]) end end
  if cerr.error ~= 0 then
    v_destroy(ret)
    error(("%s.%s 调用失败 err=%d arg=%d"):format(cls, method, cerr.error, cerr.argument))
  end
  local out
  if want == "int" then out = as_int(ret)
  elseif want == "bool" then out = as_bool(ret)
  elseif want == "obj" then out = as_obj(ret)
  elseif want == "vec2" then out = { as_vec2(ret) }
  end
  if keep and (out ~= nil) then
    keep_seq = keep_seq + 1
    keepalive[keep_seq] = ret
    return out, keep_seq
  end
  v_destroy(ret)
  return out
end

-- ── StringName 缓存 ───────────────────────────────────────
local sn_cache = {}
function G.sn(s)
  local b = sn_cache[s]
  if not b then b = ffi.new("uint8_t[8]"); ifn.sn_new(b, s); sn_cache[s] = b end
  return b
end

-- ── API 存在性探针 ─────────────────────────────────────────
-- 直接问 ClassDB::get_method（不 bind、不抛错）。门禁用它把「代码里写的
-- 每个 Class.method 在引擎里是否还在」核一遍：光靠跑冒烟抓不到没走到的分支
-- —— Input.get_mouse_position 就是这么在门禁全绿的情况下溜进去的。
function G.has_method(cls, method) return G.get_method(G.sn(cls), G.sn(method)) ~= nil end

-- ── 启动 ───────────────────────────────────────────────────
function G.boot(opts)
  opts = opts or {}
  local LIB = assert(os.getenv("LIBGODOT"), "需要 LIBGODOT=<libgodot.so>")
  local lib = ffi.load(LIB)
  local getproc
  local function noop() end
  local init_cb = ffi.cast("InitFn", function(gp, plib, r_init)
    getproc = gp
    r_init.minimum_initialization_level = 2
    r_init.initialize = ffi.cast("InitLevelCb", noop)
    r_init.deinitialize = ffi.cast("DeinitLevelCb", noop)
    return 1
  end)
  -- Main::setup(argv[0], ...)：模板构建禁用 --path/--main-pack，项目根只能从 argv[0] 传；
  -- 但实测 argv[0] 给目录也不认（会退回「宿主可执行文件旁找 <名字>.pck」），
  -- 所以必须有 <宿主>.pck（见 game/godot/run.sh 的自动重建）。
  local proj = opts.project or os.getenv("GD_PROJECT") or "iso_game"
  local argv = ffi.new("char*[2]")
  local cproj = ffi.new("char[?]", #proj + 1, proj)
  argv[0] = cproj
  local argc = 1
  inst = lib.libgodot_create_godot_instance(argc, argv, init_cb)
  assert(inst ~= nil and getproc ~= nil, "引擎创建失败")

  local function I(n) local p = getproc(n); assert(p, "接口缺 " .. n); return p end
  ifn.sn_new     = ffi.cast("void(*)(void*,const char*)", I("string_name_new_with_utf8_chars"))
  ifn.mb_call    = ffi.cast("void(*)(void*,void*,const void*const*,int64_t,void*,CallError*)",
                            I("object_method_bind_call"))
  ifn.construct  = ffi.cast("void*(*)(const void*)", I("classdb_construct_object2"))
  ifn.singleton  = ffi.cast("void*(*)(const void*)", I("global_get_singleton"))
  ifn.variant_new_nil = ffi.cast("void(*)(void*)", I("variant_new_nil"))
  ifn.variant_destroy = ffi.cast("void(*)(void*)", I("variant_destroy"))
  local from_t = ffi.cast("void*(*)(int32_t)", I("get_variant_from_type_constructor"))
  local to_t   = ffi.cast("void*(*)(int32_t)", I("get_variant_to_type_constructor"))
  ifn.callable_custom = ffi.cast("void(*)(void*, CallableCustomInfo2*)", I("callable_custom_create2"))
  vfrom, vto = {}, {}
  -- 只取实际用到的类型（其它类型问引擎会打 ERROR 噪声）
  for _, t in ipairs({1, 2, 3, 4, 5, 6, 7, 8, 11, 20, 21, 22, 24, 25, 27, 28, 35}) do
    vfrom[t] = ffi.cast("void(*)(void*,const void*)", from_t(t))
    vto[t]   = ffi.cast("void(*)(void*,const void*)", to_t(t))
  end

  local handle = ffi.C.dlopen(LIB, 2)
  G.get_method = ffi.cast("void*(*)(const void*,const void*)",
    find_sym(handle, {"_ZN7ClassDB10get_methodERK10StringNameS2_"}, "ClassDB::get_method"))
  s_ctor = ffi.cast("void(*)(void*,const char*)", I("string_new_with_utf8_chars"))
  local dt = ffi.C.dlsym(handle, "_ZN6StringD1Ev")
  if dt ~= nil then s_dtor = ffi.cast("void(*)(void*)", dt) end

  -- 引擎起来：GodotInstance 的方法没有 ClassDB 名（只有 auto-bind），
  -- 但 libgodot 把符号导出了 → 直接 dlsym 调 C++ 成员函数，不猜 hash
  ifn.classdb_bind = ffi.cast("void*(*)(const void*,const void*,int64_t)", I("classdb_get_method_bind"))
  local lib_handle = ffi.C.dlopen(LIB, 2)
  local start_p = ffi.C.dlsym(lib_handle, "_ZN13GodotInstance5startEv")
  local iter_p = ffi.C.dlsym(lib_handle, "_ZN13GodotInstance9iterationEv")
  assert(start_p ~= nil and iter_p ~= nil, "缺 GodotInstance 符号")
  gi_start = ffi.cast("bool(*)(void*)", start_p)
  gi_iter = ffi.cast("bool(*)(void*)", iter_p)
  if not gi_start(inst) then error("引擎 start() 失败") end

  -- 场景：SceneTree → root → 我们的 CanvasItem
  local engine = ifn.singleton(G.sn("Engine"))
  tree = mcall(engine, "Engine", "get_main_loop", nil, "obj")
  root = mcall(tree, "SceneTree", "get_root", nil, "obj")
  if opts.width and opts.height then
    mcall(root, "Window", "set_size", {v_vec2i(opts.width, opts.height)})
  end
  if opts.title then
    local v, buf = v_str(opts.title)
    mcall(root, "Window", "set_title", {v})
    if s_dtor then s_dtor(buf) end
  end
  G._bg = opts.bg or {1, 1, 1, 1}
  G._w, G._h = opts.width or 1280, opts.height or 720
  canvas = ifn.construct(G.sn("Node2D"))
  mcall(root, "Node", "add_child", {v_obj(canvas)})
  G.canvas, G.root, G.tree = canvas, root, tree
  G.token = ffi.new("int[1]")
  return G
end

-- ── 回调（draw / frame）───────────────────────────────────
local draw_fn, frame_fn
function G.on_draw(fn)
  draw_fn = fn
  local cb = ffi.cast("CallableCustomCall", function(ud, args, argc, r_ret, r_err)
    ifn.variant_new_nil(r_ret)
    r_err.error = 0
    local ok, e = pcall(function()
      G.rect(0, 0, G._w, G._h, G._bg, true)   -- 背景
      fn()
    end)
    if not ok then io.stderr:write("draw 出错: " .. tostring(e) .. "\n") end
  end)
  local info = ffi.new("CallableCustomInfo2")
  info.callable_userdata = ffi.cast("void*", 1)
  info.token = G.token
  info.object_id = 0
  info.call_func = ffi.cast("void*", cb)
  local callable = ffi.new("uint8_t[32]")
  ifn.callable_custom(callable, info)
  mcall(canvas, "Object", "connect",
        {v_sname("draw"), v_new(T_CALLABLE, callable)}, "int")
end

function G.redraw() mcall(canvas, "CanvasItem", "queue_redraw", nil) end

-- 跑一帧（返回 true = 引擎要求退出）
local mb_iter
function G.frame(dt)
  if frame_fn then frame_fn(dt or (1 / 60)) end
  mcall(canvas, "CanvasItem", "queue_redraw", nil)
  return gi_iter(inst)   -- true = 引擎要求退出
end

function G.on_frame(fn) frame_fn = fn end

-- opts.dt = 固定步长（无人值守抓图 / 可复现）；opts.each(i) 每帧回调（截图钩子用）
function G.run(nframes, opts)
  opts = opts or {}
  nframes = nframes or 600
  local fixed, each = opts.dt, opts.each
  local t0 = os.clock()
  for i = 1, nframes do
    local dt
    if fixed then dt = fixed else
      dt = math.max(1 / 240, math.min(1 / 20, os.clock() - t0))
      t0 = os.clock()
    end
    if each then each(i, dt) end
    if G.frame(dt) then return i end
  end
  return nframes
end

function G.quit() inst = inst end

-- ── 截图：root viewport → Image → png ────────────────────
function G.capture(path)
  local tex, tok_tex = mcall(root, "Viewport", "get_texture", nil, "obj", true)
  local img, tok_img = mcall(tex, "ViewportTexture", "get_image", nil, "obj", true)
  local v, buf = v_str(path)
  mcall(img, "Image", "save_png", {v})
  if s_dtor then s_dtor(buf) end
  G.unkeep(tok_img); G.unkeep(tok_tex)
  return path
end

-- ── 绘制原语（只在 draw 回调里调）──────────────────────────
local function C(col, cls, method, args)
  return mcall(canvas, cls, method, args)
end

function G.rect(x, y, w, h, col, filled, width)
  C(col, "CanvasItem", "draw_rect",
    {v_rect2(x, y, w, h), v_color(col), v_bool(filled ~= false),
     v_float(width or -1), v_bool(false)})
end

function G.line(x1, y1, x2, y2, col, width)
  C(col, "CanvasItem", "draw_line",
    {v_vec2(x1, y1), v_vec2(x2, y2), v_color(col), v_float(width or 1), v_bool(false)})
end

function G.circle(x, y, r, col, filled, width)
  C(col, "CanvasItem", "draw_circle",
    {v_vec2(x, y), v_float(r), v_color(col), v_bool(filled ~= false),
     v_float(width or -1), v_bool(false)})
end

function G.arc(x, y, r, a0, a1, col, width)
  C(col, "CanvasItem", "draw_arc",
    {v_vec2(x, y), v_float(r), v_float(a0), v_float(a1), v_int(24),
     v_color(col), v_float(width or 1), v_bool(false)})
end

function G.transform(x, y, rot, sx, sy)
  C(nil, "CanvasItem", "draw_set_transform",
    {v_vec2(x, y), v_float(rot or 0), v_vec2(sx or 1, sy or 1)})
end

function G.reset_transform()
  C(nil, "CanvasItem", "draw_set_transform_matrix", {v_transform(1, 0, 0, 1, 0, 0)})
end

-- 任意平行四边形：(cx,cy) 为中心，a=(ax,ay) 与 b=(bx,by) 是两个「半轴」向量，
-- 于是 4 个顶点 = C±a±b。等距图里所有面都是平行四边形的仿射像，
-- 一个 quad 就能覆盖菱形 / 墙面 / 侧面 / 顶面。
function G.quad(cx, cy, ax, ay, bx, by, col, filled, width)
  C(col, "CanvasItem", "draw_set_transform_matrix",
    {v_transform(ax, ay, bx, by, cx, cy)})
  -- -1..1 的单位方块：乘以基向量后 4 顶点正好落在 C±a±b
  C(col, "CanvasItem", "draw_rect",
    {v_rect2(-1, -1, 2, 2), v_color(col), v_bool(filled ~= false),
     v_float(width or -1), v_bool(false)})
  G.reset_transform()
end

-- 等距菱形：（cx,cy）中心，w/h = 对角线长
-- w,h = 完整对角线长（顶点在 (±w/2,0) 与 (0,±h/2)）
function G.diamond(cx, cy, w, h, col, filled, width)
  G.quad(cx, cy, w / 2, 0, 0, h / 2, col, filled, width)
end

-- 等距立方体的一块面：给定格心、两个半轴，直接透给 quad（别名，便于写图）
G.face = G.quad

-- 贴图：draw_texture_rect(texture, rect, tile, modulate)
function G.image(tex, x, y, w, h, col, tile)
  C(col, "CanvasItem", "draw_texture_rect",
    {v_obj(tex), v_rect2(x, y, w, h), v_bool(tile or false), v_color(col)})
end

-- 贴图（带旋转/缩放）：draw_set_transform + draw_texture_rect
function G.image_ex(tex, x, y, w, h, rot, sx, sy, ox, oy, col)
  C(col, "CanvasItem", "draw_set_transform",
    {v_vec2(x, y), v_float(-(rot or 0)), v_vec2(sx or 1, sy or 1)})
  C(col, "CanvasItem", "draw_texture_rect",
    {v_obj(tex), v_rect2(-(ox or 0), -(oy or 0), w, h), v_bool(false), v_color(col)})
  C(col, "CanvasItem", "draw_set_transform", {v_vec2(0, 0), v_float(0), v_vec2(1, 1)})
end

-- 文字：draw_string(font, pos, text, align, width, size, modulate)
function G.text(font, x, y, str, size, col)
  local v, buf = v_str(str)
  C(col, "CanvasItem", "draw_string",
    {v_obj(font), v_vec2(x, y), v, v_int(0), v_float(-1), v_int(size or 16), v_color(col)})
  if s_dtor then s_dtor(buf) end
end

function G.text_width(font, str, size)
  local v, buf = v_str(str)
  local w = mcall(font, "Font", "get_string_size",
                  {v, v_int(0), v_float(-1), v_int(size or 16)}, "int")
  if s_dtor then s_dtor(buf) end
  return w
end

-- 椭圆 / 压扁圆：用 transform 缩放圆来画（CanvasItem 没有 draw_ellipse）
function G.ellipse(x, y, rx, ry, col, filled, width)
  C(col, "CanvasItem", "draw_set_transform",
    {v_vec2(x, y), v_float(0), v_vec2(rx / math.max(ry, 1e-4), 1)})
  C(col, "CanvasItem", "draw_circle",
    {v_vec2(0, 0), v_float(ry), v_color(col), v_bool(filled ~= false),
     v_float(width or -1), v_bool(false)})
  G.reset_transform()
end

-- ── 输入（Engine 的 Input 单例，按名字查键状态）──────────────
-- 键名 → Godot Key 码（只列用到的；其它给数字直接用）
local KEYS = { space = 32, r = 82, w = 87, q = 81, p = 80, ["1"] = 49, ["2"] = 50, ["3"] = 51,
               escape = 4194305, enter = 4194309, f2 = 4194333 }
local input_singleton
local function inp()
  if not input_singleton then input_singleton = ifn.singleton(G.sn("Input")) end
  return input_singleton
end
function G.key_down(name) return mcall(inp(), "Input", "is_key_pressed", {v_int(type(name) == "number" and name or (KEYS[name] or 0))}, "bool") end
function G.mouse_down(btn) return mcall(inp(), "Input", "is_mouse_button_pressed", {v_int(btn or 1)}, "bool") end
-- Godot 4 的 Input 已没有 get_mouse_position（实测 4.7.2 返回 nil）：
-- 窗口内坐标走 root Viewport，屏幕坐标走 DisplayServer。
function G.mouse_pos() local v = mcall(root, "Viewport", "get_mouse_position", nil, "vec2"); return v[1], v[2] end
-- 边沿触发：has_just_pressed 不行（那是 GDScript InputEvent），自己做按下沿检测
local prev_key, prev_mouse = {}, false
function G.key_pressed(name)   -- 本帧刚按下（沿）
  local d = G.key_down(name)
  local p = prev_key[name] == true
  prev_key[name] = d
  return d and not p
end
function G.mouse_clicked(btn)
  local d = G.mouse_down(btn)
  local p = prev_mouse
  prev_mouse = d
  return d and not p
end

-- ── 资源 ───────────────────────────────────────────────────
-- Image.load_from_file(path) 静态 → ImageTexture.create_from_image(img) 静态
function G.load_texture(path)
  local v, buf = v_str(path)
  local img, tok_img = mcall(nil, "Image", "load_from_file", {v}, "obj", true)
  if s_dtor then s_dtor(buf) end
  assert(img ~= nil, "贴图加载失败: " .. path)
  local tex = mcall(nil, "ImageTexture", "create_from_image", {v_obj(img)}, "obj", true)
  G.unkeep(tok_img)
  assert(tex ~= nil, "贴图创建失败: " .. path)
  return tex
end

function G.load_font(path)
  local f = ifn.construct(G.sn("FontFile"))
  local v, buf = v_str(path)
  mcall(f, "FontFile", "load_dynamic_font", {v})
  if s_dtor then s_dtor(buf) end
  return G.keep(f)
end

function G.shutdown()
  if inst then ffi.load(os.getenv("LIBGODOT")).libgodot_destroy_godot_instance(inst); inst = nil end
end

return G
