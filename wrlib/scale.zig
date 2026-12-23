//! Changing the size of images, turning and mirroring them.

const std = @import("std");
const common = @import("common.zig");
const image_zig = @import("image.zig");
const Image = image_zig.Image;
const gpa = common.gpa;

/// Fast: takes the pixel that is next to the place.
export fn RScaleImage(image: ?*const Image, width: c_uint, height: c_uint) ?*Image {
    const source = image orelse return null;
    if (width == source.width and height == source.height) return image_zig.RCloneImage(source);
    const new = Image.create(width, height, source.format) catch return common.failed(.no_memory);
    if (new.bytes().len == 0) return new;
    if (source.bytes().len == 0) {
        @memset(new.bytes(), 0);
        return new;
    }
    switch (source.channels()) {
        inline 3, 4 => |n| scaleRows(n, source, new),
        else => unreachable,
    }
    return new;
}

fn scaleRows(comptime n: usize, source: *const Image, new: *Image) void {
    // In fixed point
    const dx = (source.w() << 16) / new.w();
    const dy = (source.h() << 16) / new.h();
    for (0..new.h()) |y| {
        const from: []const [n]u8 = @ptrCast(source.row((y * dy) >> 16));
        const to: [][n]u8 = @ptrCast(new.row(y));
        for (to, 0..) |*pixel, x| pixel.* = from[(x * dx) >> 16];
    }
}

/// Which pixels of the source make up one pixel of the result.
const Contributions = struct {
    first: []Entry,
    /// All pixels have the same number of entries. The rest have no weight.
    count: usize,

    const Entry = struct { index: usize, weight: f64 };

    /// How far a pixel has an influence.
    const support = 2.0;

    /// Catmull-Rom
    fn filter(distance: f64) f64 {
        const t = @abs(distance);
        const tt = t * t;
        if (t < 1.0) return (1.5 * t * tt) - (2.5 * tt) + 1.0;
        if (t < 2.0) return (-0.5 * t * tt) + (2.5 * tt) - (4.0 * t) + 2.0;
        return 0.0;
    }

    fn create(source_len: usize, len: usize) error{OutOfMemory}!Contributions {
        const scale = @as(f64, @floatFromInt(len)) / @as(f64, @floatFromInt(source_len));
        const spread = if (scale < 1.0) 1.0 / scale else 1.0;
        const width = if (scale < 1.0) support / scale else support;
        const count: usize = @intFromFloat(@ceil(width * 2 + 1));
        const all = try gpa.alloc(Entry, count * len);
        @memset(all, .{ .index = 0, .weight = 0 });
        for (0..len) |i| {
            const center = @as(f64, @floatFromInt(i)) / scale;
            const left: i64 = @intFromFloat(@ceil(center - width));
            const right: i64 = @intFromFloat(@floor(center + width));
            for (all[i * count ..][0..@intCast(right - left + 1)], 0..) |*entry, k| {
                const j = left + @as(i64, @intCast(k));
                entry.* = .{
                    .index = mirror(j, @intCast(source_len)),
                    .weight = filter((center - @as(f64, @floatFromInt(j))) / spread) / spread,
                };
            }
        }
        return .{ .first = all, .count = count };
    }

    /// Beyond the edge it goes on with the mirrored image. One that is very
    /// small may end there again.
    fn mirror(index: i64, len: i64) usize {
        const inside = if (index < 0) -index else if (index >= len) 2 * len - 1 - index else index;
        return @intCast(std.math.clamp(inside, 0, len - 1));
    }

    fn of(contributions: Contributions, i: usize) []const Entry {
        return contributions.first[i * contributions.count ..][0..contributions.count];
    }

    fn free(contributions: Contributions) void {
        gpa.free(contributions.first);
    }
};

/// Slow, but looks better. The result has no alpha channel.
export fn RSmoothScaleImage(source: *const Image, width: c_uint, height: c_uint) ?*Image {
    return smoothScale(source, width, height) catch common.failed(.no_memory);
}

fn smoothScale(source: *const Image, width: usize, height: usize) error{OutOfMemory}!*Image {
    const new = try Image.create(width, height, .rgb);
    errdefer new.release();
    if (new.bytes().len == 0) return new;
    if (source.bytes().len == 0) {
        @memset(new.bytes(), 0);
        return new;
    }

    const wide = try Image.create(width, source.h(), .rgb);
    defer wide.release();
    const columns: Contributions = try .create(source.w(), width);
    defer columns.free();
    for (0..source.h()) |y| {
        const from = source.row(y);
        for (0..width) |x| {
            var sum: [3]f64 = @splat(0);
            for (columns.of(x)) |entry| {
                for (&sum, from[entry.index * source.channels() ..][0..3]) |*s, value| s.* += @as(f64, @floatFromInt(value)) * entry.weight;
            }
            for (wide.pixel(x, y), sum) |*b, s| b.* = toByte(s);
        }
    }

    const rows: Contributions = try .create(source.h(), height);
    defer rows.free();
    const sums = try gpa.alloc(f64, wide.row(0).len);
    defer gpa.free(sums);
    for (0..height) |y| {
        @memset(sums, 0);
        for (rows.of(y)) |entry| {
            for (sums, wide.row(entry.index)) |*s, value| s.* += @as(f64, @floatFromInt(value)) * entry.weight;
        }
        for (new.row(y), sums) |*b, s| b.* = toByte(s);
    }
    return new;
}

fn toByte(value: f64) u8 {
    return @intFromFloat(std.math.clamp(value, 0, 255));
}

const Turn = enum { mirror_x, mirror_y, right, half, left };

fn turned(source: *const Image, comptime turn: Turn) ?*Image {
    const sideways = turn == .right or turn == .left;
    const w = source.w();
    const h = source.h();
    const new = Image.create(if (sideways) h else w, if (sideways) w else h, source.format) catch
        return common.failed(.no_memory);
    switch (source.channels()) {
        inline 3, 4 => |n| turnRows(n, source, new, turn),
        else => unreachable,
    }
    return new;
}

fn turnRows(comptime n: usize, source: *const Image, new: *Image, comptime turn: Turn) void {
    const w = source.w();
    const h = source.h();
    for (0..h) |y| for (@as([]const [n]u8, @ptrCast(source.row(y))), 0..) |*from, x| {
        const to = switch (turn) {
            .mirror_x => new.pixel(w - 1 - x, y),
            .mirror_y => new.pixel(x, h - 1 - y),
            .right => new.pixel(h - 1 - y, x),
            .half => new.pixel(w - 1 - x, h - 1 - y),
            .left => new.pixel(y, w - 1 - x),
        };
        to[0..n].* = from.*;
    };
}

/// Clockwise, and only in steps of 90 degrees. Other angles give a copy.
export fn RRotateImage(image: *const Image, angle: f32) ?*Image {
    // Less than one pixel in an image with 4096
    const tolerance = 0.00699;
    const degrees = @mod(angle, 360.0);
    if (@abs(degrees - 90) < tolerance) return turned(image, .right);
    if (@abs(degrees - 180) < tolerance) return turned(image, .half);
    if (@abs(degrees - 270) < tolerance) return turned(image, .left);
    return image_zig.RCloneImage(image);
}

/// Bits that can be combined, as in wraster.h
const Flip = packed struct(c_uint) { horizontal: bool, vertical: bool, _: u30 };

export fn RFlipImage(image: ?*Image, flip: Flip) ?*Image {
    const source = image orelse return null;
    if (flip.horizontal and flip.vertical) return turned(source, .half);
    if (flip.horizontal) return turned(source, .mirror_x);
    if (flip.vertical) return turned(source, .mirror_y);
    source.ref_count += 1;
    return source;
}

const testing = std.testing;

test "all small sizes, also of nothing" {
    for ([_]image_zig.Format{ .rgb, .rgba }) |format| for (0..5) |w| for (0..5) |h| {
        const source = try image_zig.testImage(w, h, format);
        defer source.release();
        for (0..7) |nw| for (0..7) |nh| {
            const fast = RScaleImage(source, @intCast(nw), @intCast(nh)).?;
            fast.release();
            const smooth = RSmoothScaleImage(source, @intCast(nw), @intCast(nh)).?;
            smooth.release();
        };
        for ([_]f32{ -90, 0, 90, 180, 270, 450, 45 }) |angle| RRotateImage(source, angle).?.release();
    };
}

test "one color stays the same when it is scaled" {
    const source = try Image.create(2, 1, .rgb);
    defer source.release();
    @memset(source.bytes(), 200);
    const new = RSmoothScaleImage(source, 30, 9).?;
    defer new.release();
    for (new.bytes()) |b| try testing.expect(b >= 198 and b <= 200);
}

test "turning four times gives the same image" {
    const source = try image_zig.testImage(5, 3, .rgba);
    defer source.release();
    var image = image_zig.RCloneImage(source).?;
    for (0..4) |_| {
        const next = RRotateImage(image, 90).?;
        image.release();
        image = next;
    }
    defer image.release();
    try testing.expectEqualSlices(u8, source.bytes(), image.bytes());
}
