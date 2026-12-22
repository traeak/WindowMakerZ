//! Lines and bevels.

const std = @import("std");
const image_zig = @import("image.zig");
const Image = image_zig.Image;
const Color = image_zig.Color;

/// RPixelOperation in wraster.h
const Operation = enum(c_uint) { normal, add, subtract, _ };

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

/// Bresenham's algorithm.
fn line(image: *Image, operation: Operation, x0: c_int, y0: c_int, x1: c_int, y1: c_int, color: Color) void {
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

export fn RDrawLine(image: *Image, x0: c_int, y0: c_int, x1: c_int, y1: c_int, color: *const Color) void {
    line(image, .normal, x0, y0, x1, y1, color.*);
}

export fn ROperateLine(image: *Image, operation: Operation, x0: c_int, y0: c_int, x1: c_int, y1: c_int, color: *const Color) void {
    line(image, operation, x0, y0, x1, y1, color.*);
}

export fn ROperateRectangle(image: *Image, operation: Operation, x0: c_int, y0: c_int, x1: c_int, y1: c_int, color: *const Color) void {
    var y = @max(0, y0);
    while (y <= @min(y1, image.height - 1)) : (y += 1) line(image, operation, x0, y, x1, y, color.*);
}

/// RBEV_... in wraster.h
const Bevel = enum(c_int) { sunken = -1, none = 0, raised = 1, raised2 = 2, raised3 = 3, _ };

export fn RBevelImage(image: *Image, bevel: Bevel) void {
    const w = image.width;
    const h = image.height;
    if (w < 3 or h < 3) return;
    const light = gray(80);
    const dark = gray(40);
    if (@backingInt(bevel) <= 0) {
        line(image, .subtract, 0, 0, w - 1, 0, dark);
        line(image, .subtract, 0, 1, 0, h - 1, dark);
        line(image, .add, 0, h - 1, w - 1, h - 1, light);
        line(image, .add, w - 1, 0, w - 1, h - 2, light);
        return;
    }

    line(image, .add, 0, 0, w - 1, 0, light);
    if (bevel == .raised3 and w > 3) line(image, .add, 1, 1, w - 3, 1, light);
    line(image, .add, 0, 1, 0, h - 1, light);
    if (bevel == .raised3 and h > 3) line(image, .add, 1, 2, 1, h - 3, light);

    if (bevel == .raised2 or bevel == .raised3) {
        const black: Color = .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 };
        line(image, .subtract, 0, h - 2, w - 3, h - 2, dark);
        line(image, .normal, 0, h - 1, w - 1, h - 1, black);
        line(image, .subtract, w - 2, 0, w - 2, h - 2, dark);
        line(image, .normal, w - 1, 0, w - 1, h - 2, black);
    } else {
        line(image, .subtract, 0, h - 1, w - 1, h - 1, dark);
        line(image, .subtract, w - 1, 0, w - 1, h - 2, dark);
    }
}

fn gray(value: u8) Color {
    return .{ .red = value, .green = value, .blue = value, .alpha = 0 };
}

const testing = std.testing;

test "lines stay inside, wherever they start and end" {
    for ([_]image_zig.Format{ .rgb, .rgba }) |format| for ([_]Operation{ .normal, .add, .subtract }) |operation| {
        for ([_]u8{ 0, 100, 255 }) |alpha| for (0..4) |width| for (0..4) |height| {
            const image = try image_zig.testImage(width, height, format);
            defer image.release();
            const color: Color = .{ .red = 200, .green = 0, .blue = 9, .alpha = alpha };
            for (0..9 * 9 * 9 * 9) |i| {
                const n: c_int = @intCast(i);
                const at = [_]c_int{ @mod(n, 9), @mod(@divTrunc(n, 9), 9), @mod(@divTrunc(n, 81), 9), @divTrunc(n, 729) };
                line(image, operation, at[0] - 3, at[1] - 3, at[2] - 3, at[3] - 3, color);
            }
            ROperateRectangle(image, operation, -2, -1000, 5, std.math.maxInt(c_int), &color);
        };
    };
}

test "a line that enters from the left" {
    const image = try Image.create(10, 10, .rgb);
    defer image.release();
    @memset(image.bytes(), 0);
    // From (-10, 0) to (9, 19): crosses the left edge at y = 10, which is outside
    RDrawLine(image, -10, 0, 9, 19, &.{ .red = 9, .green = 9, .blue = 9, .alpha = 255 });
    for (image.bytes()) |b| try testing.expectEqual(0, b);
    // From (-5, 0) to (4, 9): crosses it at y = 5
    RDrawLine(image, -5, 0, 4, 9, &.{ .red = 9, .green = 9, .blue = 9, .alpha = 255 });
    for (0..5) |i| try testing.expectEqual(9, image.pixel(i, 5 + i)[0]);
}

test "a transparent line does not touch the pixels beside it" {
    const image = try Image.create(3, 1, .rgb);
    defer image.release();
    @memset(image.bytes(), 100);
    RDrawLine(image, 1, 0, 1, 0, &.{ .red = 0, .green = 0, .blue = 0, .alpha = 128 });
    try testing.expectEqualSlices(u8, &.{ 100, 100, 100, 49, 49, 49, 100, 100, 100 }, image.bytes());
}
