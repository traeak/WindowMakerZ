//! Images in memory, and drawing on them. This is what wrlib and the renderer of
//! the window manager have in common. Knows nothing about X.

const std = @import("std");
const builtin = @import("builtin");
const draw = @import("draw.zig");
pub const Operation = draw.Operation;

/// C code may free this memory with free().
const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

pub const Color = extern struct {
    red: u8,
    green: u8,
    blue: u8,
    alpha: u8,

    pub fn rgb(color: Color) [3]u8 {
        return .{ color.red, color.green, color.blue };
    }
};

pub const Format = enum(c_uint) { rgb, rgba, _ };

/// RImage in wraster.h. Each pixel has 3 or 4 bytes; there is nothing between
/// the rows.
pub const Image = extern struct {
    data: [*]u8,
    width: c_int,
    height: c_int,
    format: Format,
    ref_count: c_int,

    /// The conversion for X may read a bit more than there is.
    const spare = 4;
    const max_size = 20000;

    /// The pixels have no value yet.
    pub fn create(new_width: usize, new_height: usize, format: Format) error{OutOfMemory}!*Image {
        if (new_width > max_size or new_height > max_size) return error.OutOfMemory;
        const image = try gpa.create(Image);
        errdefer gpa.destroy(image);
        image.* = .{
            .data = undefined,
            .width = @intCast(new_width),
            .height = @intCast(new_height),
            .format = format,
            .ref_count = 1,
        };
        image.data = (try gpa.alloc(u8, image.size() + spare)).ptr;
        return image;
    }

    pub fn release(image: *Image) void {
        image.ref_count -= 1;
        if (image.ref_count > 0) return;
        gpa.free(image.data[0 .. image.size() + spare]);
        gpa.destroy(image);
    }

    pub fn clone(image: *const Image) error{OutOfMemory}!*Image {
        const new = try create(image.w(), image.h(), image.format);
        @memcpy(new.bytes(), image.bytes());
        return new;
    }

    pub fn w(image: *const Image) usize {
        return @intCast(image.width);
    }

    pub fn h(image: *const Image) usize {
        return @intCast(image.height);
    }

    pub fn channels(image: *const Image) usize {
        return if (image.format == .rgba) 4 else 3;
    }

    fn size(image: *const Image) usize {
        return image.w() * image.h() * image.channels();
    }

    pub fn bytes(image: *const Image) []u8 {
        return image.data[0..image.size()];
    }

    pub fn row(image: *const Image, y: usize) []u8 {
        const stride = image.w() * image.channels();
        return image.data[y * stride ..][0..stride];
    }

    pub fn pixel(image: *const Image, x: usize, y: usize) []u8 {
        return image.row(y)[x * image.channels() ..][0..image.channels()];
    }

    /// Copies the first row to all others.
    pub fn repeatFirstRow(image: *const Image) void {
        for (1..@max(1, image.h())) |y| @memcpy(image.row(y), image.row(0));
    }

    pub fn fill(image: *const Image, color: Color) void {
        if (image.height == 0) return;
        const value = color.rgb() ++ [1]u8{color.alpha};
        for (image.row(0), 0..) |*b, i| b.* = value[i % image.channels()];
        image.repeatFirstRow();
    }

    pub const line = draw.line;
};

/// Mixes one channel. This is not exact, all of alpha is only 255/256.
pub fn blend(below: u8, above: u8, alpha: u32) u8 {
    return @intCast((below * (255 - alpha) + above * alpha) / 256);
}

/// Puts a pixel on another one that may be transparent too.
fn blendAlpha(below: *[4]u8, above: [3]u8, alpha: u32) void {
    const result = alpha + divide255(below[3] * (255 - alpha));
    if (result != 0 and alpha == result) {
        below[0..3].* = above;
    } else if (result != 0 and alpha != 0) {
        const ratio = (alpha << 8) / result;
        for (below[0..3], above) |*b, a| b.* = @intCast((b.* * (256 - ratio) + a * ratio) >> 8);
    }
    below[3] = @intCast(result);
}

/// With rounding.
fn divide255(value: u32) u32 {
    const t = value + 0x80;
    return ((t >> 8) + t) >> 8;
}

/// The part of two images that lies on each other.
pub const Area = struct {
    source_x: usize,
    source_y: usize,
    x: usize,
    y: usize,
    width: usize,
    height: usize,

    pub fn clip(dest: *const Image, source: *const Image, sx: c_int, sy: c_int, width: c_uint, height: c_uint, dx: c_int, dy: c_int) ?Area {
        const xs = clipOne(dest.width, source.width, sx, width, dx) orelse return null;
        const ys = clipOne(dest.height, source.height, sy, height, dy) orelse return null;
        return .{ .source_x = xs[0], .source_y = ys[0], .x = xs[1], .y = ys[1], .width = xs[2], .height = ys[2] };
    }

    /// Returns the start in the source and in the destination, and the length.
    fn clipOne(dest_len: i64, source_len: i64, source_start: i64, wanted: c_uint, start: i64) ?[3]usize {
        // Callers compute it, and it may have become negative
        const len: i64 = @as(c_int, @bitCast(wanted));
        const cut = @max(0, -start, -source_start);
        const end = @min(len, dest_len - start, source_len - source_start);
        if (end <= cut) return null;
        return .{ @intCast(source_start + cut), @intCast(start + cut), @intCast(end - cut) };
    }
};

/// Without an opacity, pixels that are not transparent are copied as they are.
pub fn combine(dest: *const Image, source: *const Image, area: Area, opacity: ?u8) void {
    // Not to decide it again for each pixel
    switch (dest.channels()) {
        inline 3, 4 => |dc| switch (source.channels()) {
            inline 3, 4 => |sc| combineRows(dc, sc, dest, source, area, opacity),
            else => unreachable,
        },
        else => unreachable,
    }
}

fn combineRows(comptime dc: usize, comptime sc: usize, dest: *const Image, source: *const Image, area: Area, opacity: ?u8) void {
    for (0..area.height) |y| {
        const to: [][dc]u8 = @ptrCast(dest.row(area.y + y)[area.x * dc ..][0 .. area.width * dc]);
        const from: []const [sc]u8 = @ptrCast(source.row(area.source_y + y)[area.source_x * sc ..][0 .. area.width * sc]);
        if (opacity == null and dc == 3 and sc == 3) {
            @memcpy(@as([]u8, @ptrCast(to)), @as([]const u8, @ptrCast(from)));
            continue;
        }
        for (to, from) |*d, *s| {
            const alpha: u32 = if (sc == 4) s[3] else 255;
            if (dc == 4) {
                blendAlpha(d, s[0..3].*, if (opacity) |o| (if (o == 255) alpha else divide255(alpha * o)) else alpha);
            } else {
                const part = if (sc == 3) opacity.? else if (opacity) |o| alpha * o / 256 else alpha;
                for (d[0..3], s[0..3]) |*b, a| b.* = blend(b.*, a, part);
            }
        }
    }
}

/// Each byte is different from its neighbours.
pub fn testImage(width: usize, height: usize, format: Format) !*Image {
    const image = try Image.create(width, height, format);
    for (image.bytes(), 0..) |*b, i| b.* = @truncate(i *% 37 +% 11);
    return image;
}

test {
    _ = draw;
}
