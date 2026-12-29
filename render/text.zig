//! Text. Pango chooses the fonts and says where each glyph goes, FreeType draws
//! the glyphs. Only `Glyph` knows about FreeType, so that something else can
//! take its place.

const std = @import("std");
const builtin = @import("builtin");
const c = @import("text_c");
const shared = @import("image");
const canvas_zig = @import("canvas.zig");
const Canvas = canvas_zig.Canvas;
const Color = shared.Color;
const Image = shared.Image;

const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

/// For what neither the name of the font nor the configuration of fontconfig
/// says.
pub const Settings = struct {
    dpi: f64 = 96,
    antialias: ?bool = null,
    hinting: ?bool = null,
    autohint: ?bool = null,
    hint_style: ?c_int = null,
    rgba: ?c_int = null,
    lcd_filter: ?c_int = null,
};

var settings: Settings = .{};
/// What the name of a font says about smooth edges. Pango does not pass that on to fontconfig, so
/// each has a map of its own that does.
const Smoothing = enum {
    unsaid,
    off,
    on,

    fn of(pattern: *c.FcPattern) Smoothing {
        var value: c.FcBool = 0;
        if (c.FcPatternGetBool(pattern, "antialias", 0, &value) != c.FcResultMatch) return .unsaid;
        return if (value == c.FcFalse) .off else .on;
    }
};

var maps: std.EnumArray(Smoothing, ?*c.PangoFontMap) = .initFill(null);
/// Pointers for `substitute`.
const each_smoothing: std.EnumArray(Smoothing, Smoothing) = .init(.{ .unsaid = .unsaid, .off = .off, .on = .on });

/// Before the first font is opened.
pub fn setSettings(new: Settings) void {
    // Also for the names of fonts, which others look at before
    _ = c.FcInit();
    settings = new;
    for (maps.values) |maybe| if (maybe) |map| {
        c.pango_ft2_font_map_set_resolution(@ptrCast(map), new.dpi, new.dpi);
        c.pango_fc_font_map_substitute_changed(@ptrCast(map));
    };
}

fn fontMap(smoothing: Smoothing) *c.PangoFontMap {
    if (maps.get(smoothing)) |map| return map;
    const map = c.pango_ft2_font_map_new().?;
    maps.set(smoothing, map);
    c.pango_ft2_font_map_set_resolution(@ptrCast(map), settings.dpi, settings.dpi);
    c.pango_fc_font_map_set_default_substitute(@ptrCast(map), substitute, @constCast(each_smoothing.getPtrConst(smoothing)), null);
    return map;
}

fn substitute(pattern: ?*c.FcPattern, data: ?*anyopaque) callconv(.c) void {
    const smoothing: *const Smoothing = @ptrCast(data.?);
    if (smoothing.* != .unsaid) {
        // Pango has already asked the configuration, without knowing this
        _ = c.FcPatternDel(pattern, "antialias");
        _ = c.FcPatternAddBool(pattern, "antialias", @intFromBool(smoothing.* == .on));
    }
    _ = c.FcConfigSubstitute(null, pattern, c.FcMatchPattern);
    inline for (.{
        .{ "antialias", settings.antialias },
        .{ "hinting", settings.hinting },
        .{ "autohint", settings.autohint },
        .{ "hintstyle", settings.hint_style },
        .{ "rgba", settings.rgba },
        .{ "lcdfilter", settings.lcd_filter },
    }) |entry| {
        if (entry[1]) |value| {
            var old: c.FcValue = undefined;
            if (c.FcPatternGet(pattern, entry[0], 0, &old) == c.FcResultNoMatch) {
                _ = if (@TypeOf(value) == bool)
                    c.FcPatternAddBool(pattern, entry[0], @intFromBool(value))
                else
                    c.FcPatternAddInteger(pattern, entry[0], value);
            }
        }
    }
    c.FcDefaultSubstitute(pattern);
}

/// Names can have a size in pixels or in points. If there is none, it is that of fontconfig.
fn pixelSize(pattern: ?*c.FcPattern) f64 {
    var size: f64 = 0;
    if (c.FcPatternGetDouble(pattern, "pixelsize", 0, &size) == c.FcResultMatch and size > 0) return size;
    if (c.FcPatternGetDouble(pattern, "size", 0, &size) != c.FcResultMatch or size <= 0) size = 12;
    return size * settings.dpi / 72;
}

pub const Font = struct {
    layout: *c.PangoLayout,
    ascent: i32,
    /// Of one line.
    height: i32,

    /// The name is one of fontconfig, such as "Sans:bold:pixelsize=12".
    pub fn open(name: [*:0]const u8) error{ OutOfMemory, FontNotFound }!*Font {
        _ = c.FcInit();
        const pattern = c.FcNameParse(name) orelse return error.FontNotFound;
        defer c.FcPatternDestroy(pattern);
        const description = c.pango_fc_font_description_from_pattern(pattern, 0) orelse return error.FontNotFound;
        defer c.pango_font_description_free(description);
        c.pango_font_description_set_absolute_size(description, pixelSize(pattern) * c.PANGO_SCALE);

        const context = c.pango_font_map_create_context(fontMap(.of(pattern))) orelse return error.OutOfMemory;
        defer c.g_object_unref(context);
        const first = c.pango_context_load_font(context, description) orelse return error.FontNotFound;
        defer c.g_object_unref(first);
        const face = c.pango_fc_font_lock_face(@ptrCast(first)) orelse return error.FontNotFound;
        defer c.pango_fc_font_unlock_face(@ptrCast(first));
        const metrics = face.*.size.*.metrics;

        const font = try gpa.create(Font);
        const ascent: i32 = @intCast(metrics.ascender >> 6);
        font.* = .{
            .layout = c.pango_layout_new(context).?,
            .ascent = ascent,
            .height = ascent - @as(i32, @intCast(metrics.descender >> 6)),
        };
        c.pango_layout_set_font_description(font.layout, description);
        return font;
    }

    pub fn close(font: *Font) void {
        c.g_object_unref(font.layout);
        gpa.destroy(font);
    }

    fn setText(font: *Font, string: []const u8) void {
        const old = std.mem.span(@as([*:0]const u8, c.pango_layout_get_text(font.layout)));
        if (!std.mem.eql(u8, old, string)) c.pango_layout_set_text(font.layout, string.ptr, @intCast(string.len));
    }

    pub fn width(font: *Font, string: []const u8) i32 {
        font.setText(string);
        var w: c_int = 0;
        c.pango_layout_get_pixel_size(font.layout, &w, null);
        return w;
    }

    pub fn draw(font: *Font, canvas: Canvas, x: i32, y: i32, string: []const u8, color: Color) void {
        font.setText(string);
        const iterator = c.pango_layout_get_iter(font.layout) orelse return;
        defer c.pango_layout_iter_free(iterator);
        while (true) {
            // There is none at the end of a line
            if (c.pango_layout_iter_get_run_readonly(iterator)) |run| {
                var logical: c.PangoRectangle = undefined;
                c.pango_layout_iter_get_run_extents(iterator, null, &logical);
                // Glyphs start at whole pixels
                const baseline = std.mem.alignForward(c_int, c.pango_layout_iter_get_baseline(iterator), c.PANGO_SCALE);
                drawRun(canvas, @ptrCast(run), x * c.PANGO_SCALE + logical.x, y * c.PANGO_SCALE + baseline, color);
            }
            if (c.pango_layout_iter_next_run(iterator) == 0) return;
        }
    }
};

/// PangoGlyphInfo, which ends with a bitfield.
const GlyphInfo = extern struct { glyph: u32, width: c_int, x_offset: c_int, y_offset: c_int, attributes: c_uint };

const empty_glyph = 0x0FFFFFFF;
const unknown_glyph = 0x10000000;

/// The position is in the units of Pango.
fn drawRun(canvas: Canvas, run: *c.PangoGlyphItem, start: c_int, baseline: c_int, color: Color) void {
    const font = run.item.*.analysis.font orelse return;
    const glyphs = run.glyphs.*;
    const infos: [*]const GlyphInfo = @ptrCast(@alignCast(glyphs.glyphs orelse return));
    var x = start;
    for (infos[0..@intCast(glyphs.num_glyphs)]) |info| {
        const left = toPixels(x + info.x_offset);
        const base = toPixels(baseline + info.y_offset);
        x += info.width;
        if (info.glyph == empty_glyph) continue;
        if (info.glyph & unknown_glyph != 0) {
            drawBox(canvas, left, base, toPixels(info.width), color);
            continue;
        }
        const glyph = Glyph.render(font, info.glyph) orelse continue;
        defer glyph.done();
        glyph.draw(canvas, left, base, color);
    }
}

fn toPixels(value: c_int) i32 {
    return (value + c.PANGO_SCALE / 2) >> 10;
}

/// For characters that no font has.
fn drawBox(canvas: Canvas, x: i32, baseline: i32, width: i32, color: Color) void {
    const right = x + width - 2;
    const top = baseline - width;
    if (right <= x) return;
    canvas.line(x, top, right, top, color);
    canvas.line(x, baseline, right, baseline, color);
    canvas.line(x, top + 1, x, baseline - 1, color);
    canvas.line(right, top + 1, right, baseline - 1, color);
}

fn getBool(pattern: ?*c.FcPattern, name: [*:0]const u8, default: bool) bool {
    var value: c.FcBool = 0;
    return if (c.FcPatternGetBool(pattern, name, 0, &value) == c.FcResultMatch) value != 0 else default;
}

fn getInt(pattern: ?*c.FcPattern, name: [*:0]const u8, default: c_int) c_int {
    var value: c_int = 0;
    return if (c.FcPatternGetInteger(pattern, name, 0, &value) == c.FcResultMatch) value else default;
}

/// A picture of a glyph, valid until `done`.
const Glyph = struct {
    font: *c.PangoFcFont,
    kind: Kind,
    pixels: [*]const u8,
    /// From one row to the next, in bytes; may be negative.
    pitch: isize,
    width: usize,
    height: usize,
    /// From the start of the glyph on the baseline to the upper left corner.
    left: i32,
    top: i32,
    /// How large to draw it. Not 1 if the font has only pictures in one size.
    scale: f64,

    const Kind = enum { mono, gray, lcd, lcd_reversed, lcd_vertical, lcd_vertical_reversed, color };

    fn render(font: *c.PangoFont, index: u32) ?Glyph {
        const fc: *c.PangoFcFont = @ptrCast(font);
        const face = c.pango_fc_font_lock_face(fc) orelse return null;
        return renderFace(fc, face, index) orelse {
            c.pango_fc_font_unlock_face(fc);
            return null;
        };
    }

    fn done(glyph: Glyph) void {
        c.pango_fc_font_unlock_face(glyph.font);
    }

    /// With the settings of fontconfig understood in the same way as Xft does.
    fn renderFace(font: *c.PangoFcFont, face: c.FT_Face, index: u32) ?Glyph {
        const pattern = c.pango_fc_font_get_pattern(font);
        const antialias = getBool(pattern, "antialias", true);
        const style = getInt(pattern, "hintstyle", c.FC_HINT_FULL);
        const rgba = if (antialias) getInt(pattern, "rgba", c.FC_RGBA_UNKNOWN) else c.FC_RGBA_NONE;
        const vertical = rgba == c.FC_RGBA_VRGB or rgba == c.FC_RGBA_VBGR;
        const lcd = vertical or rgba == c.FC_RGBA_RGB or rgba == c.FC_RGBA_BGR;
        const scalable = face.*.face_flags & c.FT_FACE_FLAG_SCALABLE != 0;

        var flags: c_int = c.FT_LOAD_COLOR;
        if (scalable and antialias and !getBool(pattern, "embeddedbitmap", false)) flags |= c.FT_LOAD_NO_BITMAP;
        if (!getBool(pattern, "hinting", true) or style == c.FC_HINT_NONE) flags |= c.FT_LOAD_NO_HINTING;
        if (getBool(pattern, "autohint", false)) flags |= c.FT_LOAD_FORCE_AUTOHINT;
        const target: c_int = if (!antialias)
            c.FT_RENDER_MODE_MONO
        else if (style > c.FC_HINT_NONE and style < c.FC_HINT_FULL)
            c.FT_RENDER_MODE_LIGHT
        else if (lcd)
            (if (vertical) c.FT_RENDER_MODE_LCD_V else c.FT_RENDER_MODE_LCD)
        else
            c.FT_RENDER_MODE_NORMAL;
        flags |= target << 16; // FT_LOAD_TARGET_()
        if (c.FT_Load_Glyph(face, index, flags) != 0) return null;

        const slot = face.*.glyph;
        if (getBool(pattern, "embolden", false)) c.FT_GlyphSlot_Embolden(slot);
        if (slot.*.format != c.FT_GLYPH_FORMAT_BITMAP) {
            if (lcd) _ = c.FT_Library_SetLcdFilter(slot.*.library, @intCast(getInt(pattern, "lcdfilter", c.FC_LCD_DEFAULT)));
            const mode: c_int = if (!antialias)
                c.FT_RENDER_MODE_MONO
            else if (lcd)
                (if (vertical) c.FT_RENDER_MODE_LCD_V else c.FT_RENDER_MODE_LCD)
            else
                c.FT_RENDER_MODE_NORMAL;
            if (c.FT_Render_Glyph(slot, @intCast(mode)) != 0) return null;
        }

        const bitmap = slot.*.bitmap;
        const buffer = bitmap.buffer orelse return null; // a space
        const kind: Kind = switch (bitmap.pixel_mode) {
            c.FT_PIXEL_MODE_MONO => .mono,
            c.FT_PIXEL_MODE_GRAY => .gray,
            c.FT_PIXEL_MODE_LCD => if (rgba == c.FC_RGBA_BGR) .lcd_reversed else .lcd,
            c.FT_PIXEL_MODE_LCD_V => if (rgba == c.FC_RGBA_VBGR) .lcd_vertical_reversed else .lcd_vertical,
            c.FT_PIXEL_MODE_BGRA => .color,
            else => return null,
        };
        var scale: f64 = 1;
        if (!scalable) {
            var size: f64 = 0;
            const have: f64 = @floatFromInt(face.*.size.*.metrics.y_ppem);
            if (c.FcPatternGetDouble(pattern, "pixelsize", 0, &size) == c.FcResultMatch and have > 0 and size > 0) scale = size / have;
        }
        return .{
            .font = font,
            .kind = kind,
            .pixels = buffer,
            .pitch = bitmap.pitch,
            .width = if (kind == .lcd or kind == .lcd_reversed) bitmap.width / 3 else bitmap.width,
            .height = if (kind == .lcd_vertical or kind == .lcd_vertical_reversed) bitmap.rows / 3 else bitmap.rows,
            .left = slot.*.bitmap_left,
            .top = slot.*.bitmap_top,
            .scale = scale,
        };
    }

    fn draw(glyph: Glyph, canvas: Canvas, x: i32, baseline: i32, color: Color) void {
        if (glyph.scale != 1) return glyph.drawScaled(canvas, x, baseline, color);
        const area: canvas_zig.Rect = .{
            .x = x + glyph.left,
            .y = baseline - glyph.top,
            .w = @intCast(glyph.width),
            .h = @intCast(glyph.height),
        };
        const r = canvas.clip.intersect(area);
        for (0..@intCast(r.h)) |i| for (0..@intCast(r.w)) |k| {
            const px = r.x + @as(i32, @intCast(k));
            const py = r.y + @as(i32, @intCast(i));
            const value, const alpha = glyph.at(@intCast(px - area.x), @intCast(py - area.y), color);
            canvas.putChannels(px, py, value, alpha);
        };
    }

    /// Takes the average of the pixels that become one.
    fn drawScaled(glyph: Glyph, canvas: Canvas, x: i32, baseline: i32, color: Color) void {
        const step = 1 / glyph.scale;
        const area: canvas_zig.Rect = .{
            .x = x + scaled(glyph.left, glyph.scale),
            .y = baseline - scaled(glyph.top, glyph.scale),
            .w = @max(1, scaled(@intCast(glyph.width), glyph.scale)),
            .h = @max(1, scaled(@intCast(glyph.height), glyph.scale)),
        };
        const r = canvas.clip.intersect(area);
        for (0..@intCast(r.h)) |i| for (0..@intCast(r.w)) |k| {
            const px = r.x + @as(i32, @intCast(k));
            const py = r.y + @as(i32, @intCast(i));
            const x0, const x1 = span(px - area.x, step, glyph.width);
            const y0, const y1 = span(py - area.y, step, glyph.height);
            var total: [3]u32 = @splat(0);
            var alpha: u32 = 0;
            for (y0..y1) |sy| for (x0..x1) |sx| {
                const value, const a = glyph.at(sx, sy, color);
                for (&total, value) |*t, v| t.* += @as(u32, v) * a[1];
                alpha += a[1];
            };
            if (alpha == 0) continue;
            for (&total) |*t| t.* /= alpha;
            const n: u32 = @intCast((x1 - x0) * (y1 - y0));
            canvas.put(px, py, .{ @intCast(total[0]), @intCast(total[1]), @intCast(total[2]) }, @intCast(alpha / n));
        };
    }

    fn scaled(value: i32, scale: f64) i32 {
        return @round(@as(f64, @floatFromInt(value)) * scale);
    }

    /// Which of the `len` pixels belong to one; at least one does.
    fn span(at_pixel: i32, step: f64, len: usize) [2]usize {
        const first: usize = @floor(@as(f64, @floatFromInt(at_pixel)) * step);
        const end: usize = @ceil(@as(f64, @floatFromInt(at_pixel + 1)) * step);
        const start = @min(first, len - 1);
        return .{ start, @max(start + 1, @min(end, len)) };
    }

    /// The color of a pixel, and the alpha of each channel.
    fn at(glyph: Glyph, x: usize, y: usize, color: Color) struct { [3]u8, [3]u8 } {
        const vertical = glyph.kind == .lcd_vertical or glyph.kind == .lcd_vertical_reversed;
        const row = glyph.rowOf(if (vertical) 3 * y else y);
        const value, var alpha: [3]u8 = switch (glyph.kind) {
            .mono => .{ color.rgb(), @splat(if (row[x / 8] & @as(u8, 0x80) >> @intCast(x % 8) != 0) 255 else 0) },
            .gray => .{ color.rgb(), @splat(row[x]) },
            .lcd => .{ color.rgb(), row[3 * x ..][0..3].* },
            .lcd_reversed => .{ color.rgb(), .{ row[3 * x + 2], row[3 * x + 1], row[3 * x] } },
            .lcd_vertical => .{ color.rgb(), .{ row[x], glyph.rowOf(3 * y + 1)[x], glyph.rowOf(3 * y + 2)[x] } },
            .lcd_vertical_reversed => .{ color.rgb(), .{ glyph.rowOf(3 * y + 2)[x], glyph.rowOf(3 * y + 1)[x], row[x] } },
            .color => color: {
                // The colors are already multiplied with alpha
                const p = row[4 * x ..][0..4];
                if (p[3] == 0) break :color .{ .{ 0, 0, 0 }, .{ 0, 0, 0 } };
                var plain: [3]u8 = undefined;
                for (&plain, [3]u8{ p[2], p[1], p[0] }) |*v, b| v.* = @intCast(@min(255, @as(u32, b) * 255 / p[3]));
                break :color .{ plain, @splat(p[3]) };
            },
        };
        if (glyph.kind != .color) for (&alpha) |*a| {
            a.* = @intCast(@as(u32, a.*) * color.alpha / 255);
        };
        return .{ value, alpha };
    }

    fn rowOf(glyph: Glyph, y: usize) [*]const u8 {
        const offset = @as(isize, @intCast(y)) * glyph.pitch;
        return if (offset >= 0) glyph.pixels + @as(usize, @intCast(offset)) else glyph.pixels - @as(usize, @intCast(-offset));
    }
};

const testing = std.testing;

test "text has a size and stays inside" {
    const font = Font.open("Sans:pixelsize=12") catch return error.SkipZigTest;
    defer font.close();
    try testing.expect(font.height >= 12 and font.ascent < font.height);
    try testing.expectEqual(0, font.width(""));
    try testing.expect(font.width("Window Maker") > font.width("Window"));
    const image = try Image.create(40, 20, .rgb);
    defer image.release();
    @memset(image.bytes(), 0);
    const color: Color = .{ .red = 255, .green = 255, .blue = 255, .alpha = 255 };
    const part = Canvas.init(image).clipped(.{ .x = 10, .y = 5, .w = 20, .h = 10 });
    for ([_][]const u8{ "Window Maker", "two\nlines", "日本語 עברית" }) |string| {
        var x: i32 = -30;
        while (x < 50) : (x += 7) part.text(font, x, 3, string, color);
    }
    var inside: usize = 0;
    for (0..20) |y| for (0..40) |x| {
        if (image.pixel(x, y)[0] == 0) continue;
        inside += 1;
        try testing.expect(part.clip.contains(@intCast(x), @intCast(y)));
    };
    try testing.expect(inside > 20);
}

test "sizes in points and names without a size" {
    const heights = [_][2][*:0]const u8{
        .{ "Sans:size=9", "Sans:pixelsize=12" },
        .{ "Sans-9", "Sans:pixelsize=12" },
        .{ "Sans", "Sans:pixelsize=16" },
        .{ "Sans:pixelsize=0", "Sans:pixelsize=16" },
        .{ "Sans:size=9:pixelsize=20", "Sans:pixelsize=20" },
    };
    for (heights) |names| {
        const font = Font.open(names[0]) catch return error.SkipZigTest;
        defer font.close();
        const same = Font.open(names[1]) catch return error.SkipZigTest;
        defer same.close();
        try testing.expectEqual(same.height, font.height);
        try testing.expectEqual(same.width("Window Maker"), font.width("Window Maker"));
    }
}

test "smooth edges only if the name does not say no" {
    var shades: [2]usize = undefined;
    for (&shades, [_][*:0]const u8{ "Sans:pixelsize=20:antialias=true", "Sans:pixelsize=20:antialias=false" }) |*n, name| {
        const font = Font.open(name) catch return error.SkipZigTest;
        defer font.close();
        const image = try Image.create(200, 30, .rgb);
        defer image.release();
        @memset(image.bytes(), 0);
        Canvas.init(image).text(font, 2, 2, "Window Maker", .{ .red = 255, .green = 255, .blue = 255, .alpha = 255 });
        n.* = 0;
        for (image.bytes()) |byte| n.* += @intFromBool(byte != 0 and byte != 255);
    }
    try testing.expect(shades[0] > 0);
    try testing.expectEqual(0, shades[1]);
}

test "pictures of a glyph in all formats" {
    const pixels = [_]u8{ 0x80, 10, 20, 255, 40, 50, 60, 70, 80, 90, 100, 110 };
    var glyph: Glyph = .{ .font = undefined, .kind = .mono, .pixels = &pixels, .pitch = 4, .width = 1, .height = 1, .left = 0, .top = 0, .scale = 1 };
    const color: Color = .{ .red = 1, .green = 2, .blue = 3, .alpha = 255 };
    try testing.expectEqual(.{ 255, 255, 255 }, glyph.at(0, 0, color)[1]);
    glyph.kind = .lcd;
    try testing.expectEqual(.{ 0x80, 10, 20 }, glyph.at(0, 0, color)[1]);
    glyph.kind = .lcd_reversed;
    try testing.expectEqual(.{ 20, 10, 0x80 }, glyph.at(0, 0, color)[1]);
    glyph.kind = .lcd_vertical;
    try testing.expectEqual(.{ 0x80, 40, 80 }, glyph.at(0, 0, color)[1]);
    glyph.kind = .color;
    try testing.expectEqual(.{ 20, 10, 0x80 }, glyph.at(0, 0, color)[0]);
    // Upside down
    glyph.kind = .gray;
    glyph.pixels = pixels[8..];
    glyph.pitch = -4;
    try testing.expectEqual(.{ 40, 40, 40 }, glyph.at(0, 1, color)[1]);
}

test "pictures that are too large are made smaller" {
    var pixels: [136 * 136 * 4]u8 = undefined;
    for (@as(*[136 * 136][4]u8, @ptrCast(&pixels))) |*p| p.* = .{ 10, 20, 30, 255 };
    const glyph: Glyph = .{ .font = undefined, .kind = .color, .pixels = &pixels, .pitch = 136 * 4, .width = 136, .height = 136, .left = 0, .top = 136, .scale = 12.0 / 136.0 };
    const image = try Image.create(20, 20, .rgb);
    defer image.release();
    @memset(image.bytes(), 0);
    glyph.draw(Canvas.init(image), 2, 15, .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 });
    var n: usize = 0;
    for (0..20) |y| for (0..20) |x| {
        if (image.pixel(x, y)[0] == 0) continue;
        n += 1;
        try testing.expectEqualSlices(u8, &.{ 30, 20, 10 }, image.pixel(x, y));
    };
    try testing.expectEqual(144, n);
}
