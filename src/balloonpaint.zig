//! The balloon: what an icon or a title bar has to say when the pointer rests on
//! it.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const fonts = @import("fonts.zig");
const paint = @import("paint.zig");
const present = @import("present.zig");
const render = @import("render");
const Canvas = render.Canvas;
const Color = render.Color;
const Font = render.Font;
const Image = render.Image;

/// Next to an object at that place.
export fn wBalloonShowText(screen: *c.WScreen, window: c.Window, x: c_int, y: c_int, w: c_int, h: c_int, string: [*c]const u8) void {
    const object: render.Rect = .{ .x = x, .y = y, .w = w, .h = h };
    if (@hasDecl(c, "SHAPED_BALLOON"))
        showBubble(screen, window, object, fonts.get(screen.info_text_font), paint.textOf(string))
    else
        showBox(screen, window, object, paint.textOf(string));
}

/// The lines, without an empty one at the end.
fn linesOf(string: []const u8) std.mem.SplitIterator(u8, .scalar) {
    return std.mem.splitScalar(u8, if (std.mem.endsWith(u8, string, "\n")) string[0 .. string.len - 1] else string, '\n');
}

fn sizeOf(font: *Font, string: []const u8) struct { i32, i32 } {
    var w: i32 = 0;
    var h: i32 = 0;
    var lines = linesOf(string);
    while (lines.next()) |line| {
        w = @max(w, font.width(line));
        h += font.height;
    }
    return .{ w, h };
}

fn drawText(canvas: Canvas, font: *Font, x: i32, y: i32, string: []const u8, color: Color) void {
    var top = y;
    var lines = linesOf(string);
    while (lines.next()) |line| {
        canvas.text(font, x, top, line, color);
        top += font.height;
    }
}

/// How far the tip of the bubble sticks out.
const tip = 12;

pub fn showBubble(screen: *c.WScreen, window: c.Window, object: render.Rect, font: *Font, string: []const u8) void {
    const text_w, const text_h = sizeOf(font, string);
    const h = @max(16, text_h + 4);
    const w = @max(h, text_w + 16);

    const right = object.x + w > screen.scr_width;
    const middle = object.x + @divTrunc(object.w, 2);
    const x = @min(if (right) @max(0, middle - w) else middle, screen.scr_width - w);
    const above = object.y - (h + tip) >= 0;
    const y = if (above) object.y - (h + tip) else object.y + object.h - 1;

    const image = Image.create(@intCast(w), @intCast(h + tip), .rgba) catch return;
    defer image.release();
    @memset(image.bytes(), 0);
    const canvas: Canvas = .init(image);
    const body: render.Rect = .{ .x = 0, .y = if (above) 0 else tip, .w = w, .h = h };

    // All of it in black gives the shape, then the inside follows in white
    const rounding = @divTrunc(h * 3, 10);
    const tip_size = @max(h, 21);
    const base = if (above) h - 1 else tip;
    const outwards: i32 = if (above) 1 else -1;
    var points = tipPoints(w, tip_size, right, base, outwards);
    roundedBox(canvas, body, rounding, paint.black);
    canvas.convex(&points, paint.black);
    present.setShape(window, image, 0);

    roundedBox(canvas, .{ .x = 1, .y = body.y + 1, .w = w - 2, .h = h - 2 }, rounding, paint.white);
    canvas.convex(&tipPoints(w, tip_size - 1, right, base - outwards, outwards), paint.white);
    // The edges of the tip are two pixels wide
    for (0..2) |_| {
        for (points[0..2], points[1..3]) |a, b| canvas.line(a[0], a[1], b[0], b[1], paint.black);
        points[0][0] += if (right) 1 else -1;
        points[2][0] -= if (right) 1 else -1;
    }

    drawText(canvas, font, 8, body.y + 2, string, paint.black);
    present.setBackground(screen.rcontext.?, window, image);
    showAt(window, x, y, w, h + tip);
}

/// The tip points to the object, so it is on the left or on the right side.
fn tipPoints(w: i32, size: i32, right: bool, base: i32, outwards: i32) [3][2]i32 {
    var points: [3][2]i32 = undefined;
    for (&points, [_]i32{ 2, 11, 7 }, [_]i32{ 0, tip, 0 }) |*point, along, out| {
        const x = @divTrunc(along * size, 16);
        point.* = .{ if (right) w - size + x else size - x, base + out * outwards };
    }
    return points;
}

fn roundedBox(canvas: Canvas, box: render.Rect, size: i32, color: Color) void {
    const right = box.x + box.w - 1 - size;
    const bottom = box.y + box.h - 1 - size;
    canvas.quarter(.top_left, box.x, box.y, size, color);
    canvas.quarter(.bottom_left, box.x, bottom, size, color);
    canvas.quarter(.top_right, right, box.y, size, color);
    canvas.quarter(.bottom_right, right, bottom, size, color);
    const half = @divTrunc(size, 2);
    canvas.fill(.{ .x = box.x, .y = box.y + half, .w = box.w, .h = box.h - size }, color);
    canvas.fill(.{ .x = box.x + half, .y = box.y, .w = box.w - size, .h = box.h }, color);
}

fn showBox(screen: *c.WScreen, window: c.Window, object: render.Rect, string: []const u8) void {
    const font = fonts.get(screen.info_text_font);
    const text_w, const text_h = sizeOf(font, string);
    const w = text_w + 8;
    const h = text_h + 4;

    const x = if (object.x < 0) 0 else if (object.x + w > screen.scr_width - 1) screen.scr_width - w else object.x;
    const above = object.y - (h + 2);
    const y = if (above < 0) @max(0, object.y + object.h) else above;

    const image = Image.create(@intCast(w), @intCast(h), .rgb) catch return;
    defer image.release();
    image.fill(boxColor(screen));
    drawText(.init(image), font, 4, 2, string, paint.colorOf(screen.window_title_color[0]));
    present.setBackground(screen.rcontext.?, window, image);
    showAt(window, x, y, w, h);
}

/// What a miniaturized window contained, and its title above that if there is one.
export fn wBalloonShowPreview(screen: *c.WScreen, window: c.Window, object_x: c_int, object_y: c_int, title: [*c]const u8, preview: *const c.RImage) void {
    const border = c.MINIPREVIEW_BORDER;
    const font = fonts.get(screen.info_text_font);
    const w: i32 = c.wPreferences.minipreview_size;
    const shortened: [*c]u8 = if (title != null) c.ShrinkString(screen.info_text_font, title, w - border * 2) else null;
    defer if (shortened != null) c.wfree(shortened);
    const title_h = if (shortened != null) sizeOf(font, paint.textOf(shortened))[1] + 4 else 0;
    const h = w + title_h;

    const x = if (object_x < 0) 0 else if (object_x + w > screen.scr_width - 1) screen.scr_width - w - 1 else object_x;
    const above = object_y - (h + 2);
    const y = if (above < 0) @max(0, object_y + c.wPreferences.icon_size) else above;

    const image = Image.create(@intCast(w), @intCast(h), .rgb) catch return;
    defer image.release();
    image.fill(boxColor(screen));
    const canvas: Canvas = .init(image);
    if (shortened != null)
        drawText(canvas, font, border, border, paint.textOf(shortened), paint.colorOf(screen.window_title_color[0]));
    const visible = w - 1 - border * 2;
    canvas.clipped(.{ .x = border, .y = border + title_h, .w = visible, .h = visible })
        .copy(@ptrCast(preview), border, border + title_h);

    present.setShape(window, null, 0);
    present.setBackground(screen.rcontext.?, window, image);
    showAt(window, x, y, w, h);
}

fn boxColor(screen: *const c.WScreen) Color {
    const texture: *const c.WTexture = screen.window_title_texture[0] orelse return paint.colorOf(screen.gray);
    return paint.colorOfX(texture.any.color);
}

fn showAt(window: c.Window, x: i32, y: i32, w: i32, h: i32) void {
    _ = c.XMoveResizeWindow(c.dpy, window, x, y, @intCast(w), @intCast(h));
    _ = c.XMapRaised(c.dpy, window);
}
