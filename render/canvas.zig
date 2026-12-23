//! A part of an image to draw on.

const std = @import("std");
const shared = @import("image");
const text_zig = @import("text.zig");
const Image = shared.Image;
const Color = shared.Color;

pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,

    /// The part that is in both. The size is 0 if there is none.
    pub fn intersect(a: Rect, b: Rect) Rect {
        const x = @max(a.x, b.x);
        const y = @max(a.y, b.y);
        return .{
            .x = x,
            .y = y,
            .w = @max(0, @min(a.x + a.w, b.x + b.w) - x),
            .h = @max(0, @min(a.y + a.h, b.y + b.h) - y),
        };
    }

    pub fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h;
    }

    pub fn isEmpty(r: Rect) bool {
        return r.w <= 0 or r.h <= 0;
    }
};

pub const Canvas = struct {
    image: *Image,
    /// Always inside of the image.
    clip: Rect,

    pub fn init(image: *Image) Canvas {
        return .{ .image = image, .clip = .{ .x = 0, .y = 0, .w = image.width, .h = image.height } };
    }

    /// Draws only inside of this too. The coordinates stay the same.
    pub fn clipped(canvas: Canvas, rect: Rect) Canvas {
        return .{ .image = canvas.image, .clip = canvas.clip.intersect(rect) };
    }

    pub fn fill(canvas: Canvas, rect: Rect, color: Color) void {
        const r = canvas.clip.intersect(rect);
        for (0..@intCast(r.h)) |i| {
            const y = r.y + @as(i32, @intCast(i));
            for (0..@intCast(r.w)) |k| canvas.put(r.x + @as(i32, @intCast(k)), y, color.rgb(), color.alpha);
        }
    }

    /// Both ends are part of the line, as in X.
    pub fn line(canvas: Canvas, x0: i32, y0: i32, x1: i32, y1: i32, color: Color) void {
        if (x0 == x1 or y0 == y1) {
            const x = @min(x0, x1);
            const y = @min(y0, y1);
            return canvas.fill(.{ .x = x, .y = y, .w = @max(x0, x1) - x + 1, .h = @max(y0, y1) - y + 1 }, color);
        }
        // Bresenham's algorithm. If two pixels are equally near it takes the
        // later one, like the X server.
        const dx: i32 = @intCast(@abs(x1 - x0));
        const dy: i32 = @intCast(@abs(y1 - y0));
        const step_x = std.math.sign(x1 - x0);
        const step_y = std.math.sign(y1 - y0);
        const long = @max(dx, dy);
        const short = @min(dx, dy);
        var x = x0;
        var y = y0;
        var err = -long;
        for (0..@intCast(long + 1)) |_| {
            if (canvas.clip.contains(x, y)) canvas.put(x, y, color.rgb(), color.alpha);
            err += 2 * short;
            const both = err >= 0;
            if (both) err -= 2 * long;
            if (both or dx >= dy) x += step_x;
            if (both or dx < dy) y += step_y;
        }
    }

    /// Fills the area between the points. As in X, the pixels on the right and
    /// the lower edges are not part of it.
    pub fn convex(canvas: Canvas, points: []const [2]i32, color: Color) void {
        const clip = canvas.clip;
        var y = clip.y;
        while (y < clip.y + clip.h) : (y += 1) {
            var left: i32 = std.math.maxInt(i32);
            var right: i32 = std.math.minInt(i32);
            for (points, 0..) |a, i| {
                const b = points[(i + 1) % points.len];
                const top, const bottom = if (a[1] < b[1]) .{ a, b } else .{ b, a };
                if (y < top[1] or y >= bottom[1]) continue;
                const x = top[0] + (std.math.divCeil(i32, (y - top[1]) * (bottom[0] - top[0]), bottom[1] - top[1]) catch unreachable);
                left = @min(left, x);
                right = @max(right, x);
            }
            if (left < right) canvas.fill(.{ .x = left, .y = y, .w = right - left, .h = 1 }, color);
        }
    }

    pub const Quarter = enum { top_left, top_right, bottom_left, bottom_right };

    /// Fills a quarter of the circle that fits in the square. As in X, a pixel
    /// belongs to it if its corner is inside; what is exactly on the border
    /// counts on the left side and at the top.
    pub fn quarter(canvas: Canvas, which: Quarter, x: i32, y: i32, size: i32, color: Color) void {
        const area = canvas.clip.intersect(.{ .x = x, .y = y, .w = size, .h = size });
        for (0..@intCast(area.h)) |i| for (0..@intCast(area.w)) |k| {
            const px = area.x + @as(i32, @intCast(k));
            const py = area.y + @as(i32, @intCast(i));
            // Twice the distance, so that the center is a whole number
            const dx = 2 * (px - x) - size;
            const dy = 2 * (py - y) - size;
            if ((dx < 0) != (which == .top_left or which == .bottom_left)) continue;
            if ((dy < 0) != (which == .top_left or which == .top_right)) continue;
            const beyond = dx * dx + dy * dy - size * size;
            if (beyond < 0 or beyond == 0 and (dx < 0 or dx == 0 and dy < 0)) canvas.put(px, py, color.rgb(), color.alpha);
        };
    }

    /// Puts another image on this one.
    pub fn draw(canvas: Canvas, source: *const Image, x: i32, y: i32) void {
        const r = canvas.clip.intersect(.{ .x = x, .y = y, .w = source.width, .h = source.height });
        for (0..@intCast(r.h)) |i| for (0..@intCast(r.w)) |k| {
            const px = r.x + @as(i32, @intCast(k));
            const py = r.y + @as(i32, @intCast(i));
            const pixel = source.pixel(@intCast(px - x), @intCast(py - y));
            canvas.put(px, py, pixel[0..3].*, if (pixel.len == 4) pixel[3] else 255);
        };
    }

    /// Like `draw`, but ignores the alpha channel of the other image.
    pub fn copy(canvas: Canvas, source: *const Image, x: i32, y: i32) void {
        const r = canvas.clip.intersect(.{ .x = x, .y = y, .w = source.width, .h = source.height });
        const n = source.channels();
        for (0..@intCast(r.h)) |i| {
            const row = source.row(@as(usize, @intCast(r.y - y)) + i);
            for (0..@intCast(r.w)) |k| {
                const to = canvas.image.pixel(@as(usize, @intCast(r.x)) + k, @as(usize, @intCast(r.y)) + i);
                to[0..3].* = row[(@as(usize, @intCast(r.x - x)) + k) * n ..][0..3].*;
                if (to.len == 4) to[3] = 255;
            }
        }
    }

    /// Paints with one color, where the alpha channel of the image says so.
    pub fn stencil(canvas: Canvas, source: *const Image, x: i32, y: i32, color: Color) void {
        const r = canvas.clip.intersect(.{ .x = x, .y = y, .w = source.width, .h = source.height });
        for (0..@intCast(r.h)) |i| for (0..@intCast(r.w)) |k| {
            const px = r.x + @as(i32, @intCast(k));
            const py = r.y + @as(i32, @intCast(i));
            const pixel = source.pixel(@intCast(px - x), @intCast(py - y));
            canvas.put(px, py, color.rgb(), if (pixel.len == 4) pixel[3] else 255);
        };
    }

    /// The point is the upper left corner of the text.
    pub fn text(canvas: Canvas, font: *text_zig.Font, x: i32, y: i32, string: []const u8, color: Color) void {
        font.draw(canvas, x, y, string, color);
    }

    /// The pixel has to be inside of the clip area.
    pub fn put(canvas: Canvas, x: i32, y: i32, color: [3]u8, alpha: u8) void {
        canvas.putChannels(x, y, color, @splat(alpha));
    }

    /// With an alpha for each channel, which text on LCD screens uses.
    pub fn putChannels(canvas: Canvas, x: i32, y: i32, color: [3]u8, alpha: [3]u8) void {
        const pixel = canvas.image.pixel(@intCast(x), @intCast(y));
        for (pixel[0..3], color, alpha) |*b, c, a| b.* = mix(b.*, c, a);
        if (pixel.len == 4) pixel[3] = mix(pixel[3], 255, alpha[1]);
    }
};

/// Exact, unlike the one of wrlib.
fn mix(below: u8, above: u8, alpha: u32) u8 {
    const t = above * alpha + below * (255 - alpha) + 128;
    return @intCast((t + (t >> 8)) >> 8);
}

const testing = std.testing;
const white: Color = .{ .red = 255, .green = 255, .blue = 255, .alpha = 255 };

fn blank(w: usize, h: usize) !*Image {
    const image = try Image.create(w, h, .rgb);
    @memset(image.bytes(), 0);
    return image;
}

fn count(image: *const Image) usize {
    var n: usize = 0;
    for (0..image.h()) |y| for (0..image.w()) |x| {
        if (image.pixel(x, y)[0] != 0) n += 1;
    };
    return n;
}

test "nothing is drawn outside" {
    const image = try blank(8, 6);
    defer image.release();
    const source = try Image.create(5, 5, .rgba);
    defer source.release();
    @memset(source.bytes(), 255);
    const part = Canvas.init(image).clipped(.{ .x = 2, .y = 1, .w = 3, .h = 4 });
    var y: i32 = -12;
    while (y < 12) : (y += 1) {
        var x: i32 = -12;
        while (x < 12) : (x += 1) {
            part.fill(.{ .x = x, .y = y, .w = 4, .h = 3 }, white);
            part.line(x, y, -x, y + 5, white);
            part.convex(&.{ .{ x, y }, .{ x + 9, y + 2 }, .{ x + 1, y + 7 } }, white);
            part.quarter(.top_left, x, y, 9, white);
            part.quarter(.bottom_right, x, y, 6, white);
            part.draw(source, x, y);
            part.copy(source, x, y);
            part.stencil(source, x, y, white);
        }
    }
    try testing.expectEqual(12, count(image));
    try testing.expectEqual(0, image.pixel(1, 1)[0]);
    try testing.expectEqual(255, image.pixel(2, 1)[0]);
    try testing.expect(part.clipped(.{ .x = 5, .y = 0, .w = 9, .h = 9 }).clip.isEmpty());
}

test "both ends of a line are drawn" {
    const image = try blank(9, 9);
    defer image.release();
    const canvas = Canvas.init(image);
    canvas.line(1, 1, 1, 4, white);
    try testing.expectEqual(4, count(image));
    canvas.line(8, 7, 3, 7, white);
    try testing.expectEqual(10, count(image));
    canvas.line(2, 0, 7, 3, white);
    try testing.expectEqual(16, count(image));
    try testing.expectEqual(255, image.pixel(2, 0)[0]);
    try testing.expectEqual(255, image.pixel(7, 3)[0]);
}

test "diagonal lines are those of the X server" {
    const image = try blank(6, 9);
    defer image.release();
    Canvas.init(image).line(0, 0, 4, 2, white);
    // Exactly between two rows at x = 1 and x = 3
    for ([_][2]usize{ .{ 0, 0 }, .{ 1, 1 }, .{ 2, 1 }, .{ 3, 2 }, .{ 4, 2 } }) |p| try testing.expectEqual(255, image.pixel(p[0], p[1])[0]);
    try testing.expectEqual(5, count(image));
}

test "the right and lower edges are not filled" {
    const image = try blank(9, 9);
    defer image.release();
    const canvas = Canvas.init(image);
    canvas.convex(&.{ .{ 1, 1 }, .{ 5, 1 }, .{ 1, 5 } }, white);
    try testing.expectEqual(4 + 3 + 2 + 1, count(image));
    try testing.expectEqual(255, image.pixel(4, 1)[0]);
    try testing.expectEqual(255, image.pixel(1, 4)[0]);
    canvas.convex(&.{ .{ 6, 6 }, .{ 8, 6 }, .{ 8, 8 }, .{ 6, 8 } }, white);
    try testing.expectEqual(10 + 4, count(image));
}

test "quarters of a circle are those of the X server" {
    // What XFillArc() draws in a square of 10 pixels: the first and the last
    // pixel of each row
    const expected = [_]struct { Canvas.Quarter, usize, []const [2]usize }{
        .{ .top_left, 1, &.{ .{ 2, 4 }, .{ 1, 4 }, .{ 1, 4 }, .{ 1, 4 } } },
        .{ .bottom_left, 5, &.{ .{ 0, 4 }, .{ 1, 4 }, .{ 1, 4 }, .{ 1, 4 }, .{ 2, 4 } } },
        .{ .top_right, 0, &.{ .{ 5, 5 }, .{ 5, 7 }, .{ 5, 8 }, .{ 5, 9 }, .{ 5, 9 } } },
        .{ .bottom_right, 5, &.{ .{ 5, 9 }, .{ 5, 9 }, .{ 5, 9 }, .{ 5, 8 }, .{ 5, 7 } } },
    };
    for (expected) |e| {
        const which, const first, const rows = e;
        const image = try blank(12, 12);
        defer image.release();
        Canvas.init(image).quarter(which, 0, 0, 10, white);
        var total: usize = 0;
        for (rows, first..) |row, y| {
            for (row[0]..row[1] + 1) |x| try testing.expectEqual(255, image.pixel(x, y)[0]);
            total += row[1] + 1 - row[0];
        }
        try testing.expectEqual(total, count(image));
    }
}

test "full alpha replaces, no alpha keeps" {
    for (0..256) |i| for (0..256) |k| {
        const a: u8 = @intCast(i);
        const b: u8 = @intCast(k);
        try testing.expectEqual(b, mix(a, b, 255));
        try testing.expectEqual(a, mix(a, b, 0));
        try testing.expectEqual(a, mix(a, a, b));
    };
}
