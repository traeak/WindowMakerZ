//! What a balloon looks like: text in a box with round corners, and a tip that points to
//! what the text is about.

const std = @import("std");
const colors = @import("draw.zig").colors;
const render = @import("render");
const Canvas = render.Canvas;
const Color = render.Color;
const Font = render.Font;
const Image = render.Image;
const Rect = render.Rect;

/// How far the tip sticks out.
const tip = 12;

/// Where it is, and at which end the tip is.
const Layout = struct {
    /// With the tip.
    place: Rect,
    /// The tip is on the right side.
    right: bool,
    /// It is above the object, so the tip is at the bottom.
    above: bool,

    fn of(object: Rect, text_w: i32, text_h: i32, screen_w: i32) Layout {
        const h = @max(16, text_h + 4);
        const w = @max(h, text_w + 16);
        const right = object.x + w > screen_w;
        const middle = object.x + @divTrunc(object.w, 2);
        const above = object.y - (h + tip) >= 0;
        return .{
            .place = .{
                .x = @min(if (right) @max(0, middle - w) else middle, screen_w - w),
                .y = if (above) object.y - (h + tip) else object.y + object.h - 1,
                .w = w,
                .h = h + tip,
            },
            .right = right,
            .above = above,
        };
    }
};

/// Of the text. It only matters if that is less high than the smallest bubble.
pub const Align = enum { top, middle };

pub const Bubble = struct {
    place: Rect,
    /// Transparent where the window has no pixels.
    image: *Image,

    /// Next to an object at that place of the screen.
    pub fn create(object: Rect, screen_w: i32, font: *Font, string: []const u8, alignment: Align) error{OutOfMemory}!Bubble {
        const text_w, const text_h = sizeOf(font, string);
        const layout: Layout = .of(object, text_w, text_h, screen_w);
        const w = layout.place.w;
        const h = layout.place.h - tip;
        const right = layout.right;

        const image = try Image.create(@intCast(w), @intCast(h + tip), .rgba);
        errdefer image.release();
        @memset(image.bytes(), 0);
        const canvas: Canvas = .init(image);
        const body: Rect = .{ .x = 0, .y = if (layout.above) 0 else tip, .w = w, .h = h };

        // All of it in black gives the shape, then the inside follows in white
        const rounding = @divTrunc(h * 3, 10);
        const tip_size = @max(h, 21);
        const base = if (layout.above) h - 1 else tip;
        const outwards: i32 = if (layout.above) 1 else -1;
        var points = tipPoints(w, tip_size, right, base, outwards);
        roundedBox(canvas, body, rounding, colors.black);
        canvas.convex(&points, colors.black);
        const shape = try Image.create(@intCast(w), @intCast(h + tip), .rgba);
        defer shape.release();
        @memcpy(shape.bytes(), image.bytes());

        roundedBox(canvas, .{ .x = 1, .y = body.y + 1, .w = w - 2, .h = h - 2 }, rounding, colors.white);
        canvas.convex(&tipPoints(w, tip_size - 1, right, base - outwards, outwards), colors.white);
        // The edges of the tip are two pixels wide
        for (0..2) |_| {
            for (points[0..2], points[1..3]) |a, b| canvas.line(a[0], a[1], b[0], b[1], colors.black);
            points[0][0] += if (right) 1 else -1;
            points[2][0] -= if (right) 1 else -1;
        }
        const text_y = switch (alignment) {
            .top => 2,
            .middle => @divTrunc(h - text_h, 2),
        };
        drawText(canvas, font, 8, body.y + text_y, string, colors.black);

        // Some of that was outside
        for (0..image.h()) |y| for (0..image.w()) |x| {
            image.pixel(x, y)[3] = shape.pixel(x, y)[3];
        };
        return .{ .place = layout.place, .image = image };
    }

    pub fn release(bubble: Bubble) void {
        bubble.image.release();
    }
};

/// The tip points to the object, so it is on the left or on the right side.
fn tipPoints(w: i32, size: i32, right: bool, base: i32, outwards: i32) [3][2]i32 {
    var points: [3][2]i32 = undefined;
    for (&points, [_]i32{ 2, 11, 7 }, [_]i32{ 0, tip, 0 }) |*point, along, out| {
        const x = @divTrunc(along * size, 16);
        point.* = .{ if (right) w - size + x else size - x, base + out * outwards };
    }
    return points;
}

fn roundedBox(canvas: Canvas, box: Rect, size: i32, color: Color) void {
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

/// The lines, without an empty one at the end.
fn linesOf(string: []const u8) std.mem.SplitIterator(u8, .scalar) {
    return std.mem.splitScalar(u8, if (std.mem.endsWith(u8, string, "\n")) string[0 .. string.len - 1] else string, '\n');
}

pub fn sizeOf(font: *Font, string: []const u8) struct { i32, i32 } {
    var w: i32 = 0;
    var h: i32 = 0;
    var lines = linesOf(string);
    while (lines.next()) |line| {
        w = @max(w, font.width(line));
        h += font.height;
    }
    return .{ w, h };
}

pub fn drawText(canvas: Canvas, font: *Font, x: i32, y: i32, string: []const u8, color: Color) void {
    var top = y;
    var lines = linesOf(string);
    while (lines.next()) |line| {
        canvas.text(font, x, top, line, color);
        top += font.height;
    }
}

test "a bubble stays on the screen and points to its object" {
    const testing = std.testing;
    const usual: Layout = .of(.{ .x = 100, .y = 200, .w = 40, .h = 20 }, 84, 26, 800);
    try testing.expectEqual(Layout{ .place = .{ .x = 120, .y = 158, .w = 100, .h = 42 }, .right = false, .above = true }, usual);
    // No room above
    const below: Layout = .of(.{ .x = 100, .y = 41, .w = 40, .h = 20 }, 84, 26, 800);
    try testing.expectEqual(Layout{ .place = .{ .x = 120, .y = 60, .w = 100, .h = 42 }, .right = false, .above = false }, below);
    // Nor on the right side
    const left: Layout = .of(.{ .x = 701, .y = 200, .w = 40, .h = 20 }, 84, 26, 800);
    try testing.expectEqual(Layout{ .place = .{ .x = 621, .y = 158, .w = 100, .h = 42 }, .right = true, .above = true }, left);
    // It fits beside the edge, but not from the middle of the object
    const pushed: Layout = .of(.{ .x = 690, .y = 200, .w = 40, .h = 20 }, 84, 26, 800);
    try testing.expectEqual(700, pushed.place.x);
    try testing.expect(!pushed.right);
    // Never narrower than high
    try testing.expectEqual(Rect{ .x = 5, .y = 72, .w = 16, .h = 28 }, Layout.of(.{ .x = 0, .y = 100, .w = 10, .h = 10 }, 0, 8, 800).place);
}
