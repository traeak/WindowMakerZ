//! Images with smooth transitions between colors.

const std = @import("std");
const common = @import("common.zig");
const image_zig = @import("image.zig");
const Image = image_zig.Image;
const Color = image_zig.Color;
const gpa = common.gpa;

const Pixel = [3]u8;

/// RGradientStyle in wraster.h
const Style = enum(c_uint) { horizontal = 2, vertical = 3, diagonal = 4, _ };

/// All colors have the same distance from each other. If there is not enough
/// room, the last ones are left out.
fn ramp(out: []Pixel, all_colors: []const *const Color) void {
    const colors = all_colors[0..@min(all_colors.len, out.len)];
    if (colors.len == 0) return;
    const len = if (colors.len > 1) out.len / (colors.len - 1) else 0;
    for (colors[0..colors.len -| 1], colors[1..], 0..) |from, to, i| {
        for (out[i * len ..][0..len], 0..) |*pixel, x| {
            for (pixel, from.rgb(), to.rgb()) |*p, a, b| p.* = between(a, b, x, len);
        }
    }
    for (out[(colors.len - 1) * len ..]) |*pixel| pixel.* = colors[colors.len - 1].rgb();
}

/// In fixed point: the step is rounded, not the value.
fn between(from: u8, to: u8, position: usize, len: usize) u8 {
    const step = @divTrunc((@as(i64, to) - from) * 65536, @as(i64, @intCast(len)));
    return @intCast((@as(i64, from) * 65536 + step * @as(i64, @intCast(position))) >> 16);
}

fn render(width: usize, height: usize, colors: []const *const Color, style: Style) error{OutOfMemory}!*Image {
    const image = try Image.create(width, height, .rgb);
    errdefer image.release();
    if (width == 0 or height == 0) return image;
    // There is no diagonal in a single row or column
    switch (if (style != .diagonal) style else if (width == 1) .vertical else if (height == 1) .horizontal else style) {
        .horizontal => {
            ramp(@ptrCast(image.row(0)), colors);
            image.repeatFirstRow();
        },
        .vertical => {
            const column = try gpa.alloc(Pixel, height);
            defer gpa.free(column);
            ramp(column, colors);
            for (column, 0..) |pixel, y| fillRow(image, y, pixel);
        },
        .diagonal => {
            const long = try gpa.alloc(Pixel, 2 * width - 1);
            defer gpa.free(long);
            ramp(long, colors[0..@min(colors.len, width, height)]);
            // Each row starts a bit later in the long one
            const step = @as(f32, @floatFromInt(width - 1)) / @as(f32, @floatFromInt(height - 1));
            var offset: f32 = 0;
            for (0..height) |y| {
                const start = @min(@as(usize, @intFromFloat(offset)), width - 1);
                @memcpy(image.row(y), @as([]const u8, @ptrCast(long[start..][0..width])));
                offset += step;
            }
        },
        _ => @memset(image.bytes(), 0),
    }
    return image;
}

fn fillRow(image: *Image, y: usize, pixel: Pixel) void {
    @memset(@as([]Pixel, @ptrCast(image.row(y))), pixel);
}

export fn RRenderGradient(width: c_uint, height: c_uint, from: *const Color, to: *const Color, style: Style) ?*Image {
    return render(width, height, &.{ from, to }, style) catch common.failed(.no_memory);
}

export fn RRenderMultiGradient(width: c_uint, height: c_uint, colors: [*:null]const ?*const Color, style: Style) ?*Image {
    const list = std.mem.span(colors);
    if (list.len == 0) return common.failed(.internal);
    return render(width, height, @ptrCast(list), style) catch common.failed(.no_memory);
}

/// Two vertical gradients that take turns, each for as many rows as it is thick.
export fn RRenderInterwovenGradient(width: c_uint, height: c_uint, colors1: *const [2]Color, thickness1: c_int, colors2: *const [2]Color, thickness2: c_int) ?*Image {
    const image = Image.create(width, height, .rgb) catch return common.failed(.no_memory);
    const colors = [_]*const [2]Color{ colors1, colors2 };
    const thickness = [_]c_int{ thickness1, thickness2 };
    var turn: usize = 0;
    var rows: c_int = 0;
    for (0..image.h()) |y| {
        var pixel: Pixel = undefined;
        for (&pixel, colors[turn][0].rgb(), colors[turn][1].rgb()) |*p, a, b| p.* = between(a, b, y, image.h());
        fillRow(image, y, pixel);
        rows += 1;
        if (rows == thickness[turn]) {
            turn = 1 - turn;
            rows = 0;
        }
    }
    return image;
}

test "gradients of all small sizes" {
    const a: Color = .{ .red = 0, .green = 255, .blue = 7, .alpha = 0 };
    const b: Color = .{ .red = 255, .green = 0, .blue = 7, .alpha = 0 };
    const colors = [_:null]?*const Color{ &a, &b, &a, &b, &b, &a };
    for ([_]Style{ .horizontal, .vertical, .diagonal }) |style| for (0..9) |width| for (0..9) |height| {
        for (0..6) |skip| {
            const image = RRenderMultiGradient(@intCast(width), @intCast(height), colors[skip..], style).?;
            defer image.release();
            if (width * height > 0) try std.testing.expectEqual(colors[skip].?.rgb(), image.pixel(0, 0)[0..3].*);
        }
        const woven = RRenderInterwovenGradient(@intCast(width), @intCast(height), &.{ a, b }, 2, &.{ b, a }, 0).?;
        woven.release();
    };
}
