-- scale.lua —— PNG 缩放（cairo FFI，零子进程）。只给「看图」链路用：
-- 截图原图 2560 宽直接喂模型太贵，缩到 ~1280 既清楚又省 token。
-- 只缩不放：目标宽 >= 原宽时调用方应该跳过。
local ffi = require("ffi")
local ok, cairo = pcall(ffi.load, "cairo")
if not ok then return nil, "libcairo 不可用" end

pcall(ffi.cdef, [[
    typedef struct _cairo_surface cairo_surface_t;
    typedef struct _cairo cairo_t;
    int              cairo_image_surface_get_width(cairo_surface_t *surface);
    int              cairo_image_surface_get_height(cairo_surface_t *surface);
    cairo_surface_t *cairo_image_surface_create_from_png(const char *filename);
    int              cairo_surface_status(cairo_surface_t *surface);
    int              cairo_surface_write_to_png(cairo_surface_t *surface, const char *filename);
    cairo_t         *cairo_create(cairo_surface_t *target);
    int              cairo_status(cairo_t *cr);
    cairo_surface_t *cairo_image_surface_create(int format, int width, int height);
    cairo_t         *cairo_create(cairo_surface_t *target);
    void             cairo_scale(cairo_t *cr, double sx, double sy);
    void             cairo_set_source_surface(cairo_t *cr, cairo_surface_t *surface, double x, double y);
    void             cairo_paint(cairo_t *cr);
    void             cairo_destroy(cairo_t *cr);
    void             cairo_surface_destroy(cairo_surface_t *surface);
]])

local M = {}
local FMT_RGB24 = 1

-- scale.png(src, dst, width) -> dst | nil, err（等比缩到 width 宽）
function M.png(src, dst, width)
  local s = cairo.cairo_image_surface_create_from_png(src)
  if cairo.cairo_surface_status(s) ~= 0 then
    cairo.cairo_surface_destroy(s)
    return nil, "读 PNG 失败: " .. src
  end
  local w, h = cairo.cairo_image_surface_get_width(s), cairo.cairo_image_surface_get_height(s)
  if width <= 0 or width >= w then
    cairo.cairo_surface_destroy(s)
    return nil, string.format("原图 %dpx >= 目标 %dpx，不放大", w, width)
  end
  local nh = math.max(1, math.floor(h * width / w + 0.5))
  local out = cairo.cairo_image_surface_create(FMT_RGB24, width, nh)
  local cr = cairo.cairo_create(out)
  cairo.cairo_scale(cr, width / w, nh / h)
  cairo.cairo_set_source_surface(cr, s, 0, 0)
  cairo.cairo_paint(cr)
  local rc = cairo.cairo_surface_write_to_png(out, dst)
  cairo.cairo_destroy(cr)
  cairo.cairo_surface_destroy(out)
  cairo.cairo_surface_destroy(s)
  if rc ~= 0 then return nil, "写 PNG 失败: " .. dst end
  return dst
end

return M
