//! Lines and bevels.

const std = @import("std");
const image_zig = @import("image.zig");
const shared = @import("image");
const Image = image_zig.Image;
const Color = image_zig.Color;
const Operation = shared.Operation;
const line = Image.line;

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
