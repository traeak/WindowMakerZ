//! Lines.

const std = @import("std");
const image_zig = @import("image.zig");
const Image = image_zig.Image;
const Color = image_zig.Color;

/// RPixelOperation in wraster.h
pub const Operation = enum(c_uint) { normal, add, subtract, _ };

fn operate(pixel: []u8, operation: Operation, color: Color) void {
    // Whoever wants to add or subtract something uses a color without alpha
    if (color.alpha == 255) {
        pixel[0..3].* = color.rgb();
        if (pixel.len == 4) pixel[3] = 255;
        return;
    }
    for (pixel[0..3], color.rgb()) |*b, c| b.* = switch (operation) {
        .normal, _ => image_zig.blend(b.*, c, color.alpha),
        .add => b.* +| c,
        .subtract => b.* -| c,
    };
    if (pixel.len == 4) pixel[3] = switch (operation) {
        .normal, _ => @intCast(color.alpha + @as(u32, pixel[3]) * (255 - color.alpha) / 256),
        .add, .subtract => @min(pixel[3], color.alpha),
    };
}

const Point = struct {
    x: i64,
    y: i64,

    /// On which sides of the image it lies outside.
    const Outside = packed struct(u4) { left: bool, right: bool, above: bool, below: bool };

    fn outside(p: Point, image: *const Image) u4 {
        return @bitCast(Outside{ .left = p.x < 0, .right = p.x >= image.width, .above = p.y < 0, .below = p.y >= image.height });
    }

    /// Where the line crosses the edge of the image that this point is beyond.
    fn moveInside(p: Point, from: Point, to: Point, image: *const Image) Point {
        const side: Outside = @bitCast(p.outside(image));
        const dx = to.x - from.x;
        const dy = to.y - from.y;
        if (side.above or side.below) {
            const y = if (side.above) 0 else image.height - 1;
            return .{ .x = from.x + @divTrunc(dx * (y - from.y), dy), .y = y };
        }
        const x = if (side.left) 0 else image.width - 1;
        return .{ .x = x, .y = from.y + @divTrunc(dy * (x - from.x), dx) };
    }
};

/// Bresenham's algorithm. Both ends are part of the line.
pub fn line(image: *const Image, operation: Operation, x0: c_int, y0: c_int, x1: c_int, y1: c_int, color: Color) void {
    if (image.width == 0 or image.height == 0) return;
    var from: Point = .{ .x = x0, .y = y0 };
    var to: Point = .{ .x = x1, .y = y1 };
    while (true) {
        const a = from.outside(image);
        const b = to.outside(image);
        if (a == 0 and b == 0) break;
        if (a & b != 0) return;
        if (a != 0) from = from.moveInside(from, to, image) else to = to.moveInside(from, to, image);
    }

    const dx = @abs(to.x - from.x);
    const dy = @abs(to.y - from.y);
    const step_x = std.math.sign(to.x - from.x);
    const step_y = std.math.sign(to.y - from.y);
    const steep = dx < dy;
    const long: i64 = @intCast(@max(dx, dy));
    const short: i64 = @intCast(@min(dx, dy));
    var p = from;
    var err: i64 = 0;
    var i: i64 = 0;
    while (true) : (i += 1) {
        operate(image.pixel(@intCast(p.x), @intCast(p.y)), operation, color);
        if (i == long) return;
        err += 2 * short;
        const both = err >= long;
        if (both) err -= 2 * long;
        if (both or !steep) p.x += step_x;
        if (both or steep) p.y += step_y;
    }
}
