//! Colors and shapes that several parts of the window manager have in common.

const std = @import("std");
const common = @import("common.zig");
const colors = @import("x11/colors.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const textures = @import("texture.zig");
const c = common.c;
const render = @import("render");
const Canvas = render.Canvas;
const Color = render.Color;

pub const black: Color = .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 };
pub const white: Color = .{ .red = 255, .green = 255, .blue = 255, .alpha = 255 };

pub fn textOf(string: [*c]const u8) []const u8 {
    return if (string == null) "" else std.mem.span(@as([*:0]const u8, string));
}

pub fn colorOf(color: c.RColor) Color {
    return .{ .red = color.red, .green = color.green, .blue = color.blue, .alpha = color.alpha };
}

pub fn gray(screen: *const screens.Screen) Color {
    return colorOf(colors.wShownColor(screen, .{ .red = 0xae, .green = 0xaa, .blue = 0xae, .alpha = 255 }));
}

pub fn darkGray(screen: *const screens.Screen) Color {
    return colorOf(colors.wShownColor(screen, .{ .red = 0x51, .green = 0x55, .blue = 0x51, .alpha = 255 }));
}

/// A black line around something, inside of its area.
pub fn drawFrame(canvas: Canvas, r: render.Rect) void {
    const right = r.x + r.w - 1;
    const bottom = r.y + r.h - 1;
    canvas.line(r.x, r.y, right, r.y, black);
    canvas.line(r.x, bottom, right, bottom, black);
    canvas.line(r.x, r.y, r.x, bottom, black);
    canvas.line(right, r.y, right, bottom, black);
}

/// The raised edge around something in a solid color. It covers all of the image.
pub fn drawBevel(canvas: Canvas, texture: *const textures.Solid) void {
    const w = canvas.image.width;
    const h = canvas.image.height;
    const next = preferences.new_style == preferences.titlebars.next;
    const light = colorOf(texture.light);
    const dark = colorOf(texture.dark);

    const inner = if (next) dark else colorOf(texture.dim);
    canvas.line(1, h - 2, w - 2, h - 2, inner);
    canvas.line(w - 2, 1, w - 2, h - 2, inner);
    const outer = if (next) light else dark;
    canvas.line(0, h - 1, w - 1, h - 1, outer);
    canvas.line(w - 1, 0, w - 1, h - 1, outer);
    const top = if (next) dark else light;
    canvas.line(0, 0, w - 2, 0, top);
    canvas.line(0, 0, 0, h - 2, top);
}
