//! How large a picture is shown.

const std = @import("std");

pub const Size = struct {
    width: c_int,
    height: c_int,

    pub fn eql(a: Size, b: Size) bool {
        return a.width == b.width and a.height == b.height;
    }

    pub fn fits(size: Size, room: Size) bool {
        return size.width <= room.width and size.height <= room.height;
    }

    /// Without what sticks out.
    pub fn cut(size: Size, room: Size) Size {
        return .{ .width = @min(size.width, room.width), .height = @min(size.height, room.height) };
    }

    /// Smaller if there is not enough room for it.
    pub fn inside(size: Size, room: Size) Size {
        if (size.fits(room)) return size;
        const result: [2]i64 = if (size.width > size.height)
            shrink(.{ size.width, size.height }, .{ room.width, room.height })
        else blk: {
            const height, const width = shrink(.{ size.height, size.width }, .{ room.height, room.width });
            break :blk .{ width, height };
        };
        return .{ .width = side(result[0]), .height = side(result[1]) };
    }

    /// Nothing if it would be too small or too large. The factor is 0 for the size of the file.
    pub fn zoomed(size: Size, factor: f32) ?Size {
        const width = grow(size.width, factor);
        const height = grow(size.height, factor);
        if (width <= 0 or height <= 0) return null;
        if (factor > 0 and (@max(width, height) > max_side or width * height > max_pixels)) return null;
        return .{ .width = side(width), .height = side(height) };
    }

    /// The factor that makes this size out of the original one, by the longer side.
    pub fn zoomFrom(size: Size, original: Size) f32 {
        const now, const before = if (original.width > original.height)
            .{ size.width, original.width }
        else
            .{ size.height, original.height };
        return @as(f32, @floatFromInt(now)) / @as(f32, @floatFromInt(before)) - 1;
    }
};

/// X counts with 16 bits.
const max_side = 32767;
/// They need four bytes each, more than once.
const max_pixels = 1 << 26;

fn grow(length: c_int, factor: f32) i64 {
    return length + @as(i64, std.math.lossyCast(c_int, @round(@as(f32, @floatFromInt(length)) * factor)));
}

fn side(length: i64) c_int {
    return @intCast(std.math.clamp(length, 1, std.math.maxInt(c_int)));
}

/// First makes the long side fit, then the other one if it still does not.
fn shrink(size: [2]i64, room: [2]i64) [2]i64 {
    const long, const short = scale(size, room[0]);
    if (short <= room[1]) return .{ long, short };
    const other, const same = scale(.{ short, long }, room[1]);
    return .{ same, other };
}

/// Gives the first side a new length. The second one follows, and the rounding of it changes the
/// first one again.
fn scale(size: [2]i64, length: i64) [2]i64 {
    const second = @divTrunc(size[1] * length, size[0]);
    // Very flat pictures still have one row, or one column
    if (second == 0) return .{ length, 1 };
    const first = @as(f64, @floatFromInt(size[0] * second)) / @as(f64, @floatFromInt(size[1]));
    return .{ @trunc(@ceil(first)), second };
}

test "pictures get smaller but not larger" {
    const room: Size = .{ .width = 1000, .height = 800 };
    const cases = [_][2][2]c_int{
        .{ .{ 300, 200 }, .{ 300, 200 } },
        .{ .{ 1000, 800 }, .{ 1000, 800 } },
        .{ .{ 2000, 1000 }, .{ 1000, 500 } },
        .{ .{ 1000, 2000 }, .{ 400, 800 } },
        .{ .{ 1100, 1000 }, .{ 880, 800 } },
        .{ .{ 3000, 2 }, .{ 1000, 1 } },
        .{ .{ 2, 3000 }, .{ 1, 800 } },
    };
    for (cases) |case| {
        const size: Size = .{ .width = case[0][0], .height = case[0][1] };
        const result = size.inside(room);
        try std.testing.expectEqual(case[1], .{ result.width, result.height });
    }
}

test "zooming" {
    const size: Size = .{ .width = 300, .height = 200 };
    try std.testing.expectEqual(Size{ .width = 360, .height = 240 }, size.zoomed(0.2).?);
    try std.testing.expectEqual(size, size.zoomed(0).?);
    try std.testing.expectEqual(null, size.zoomed(-1));
    try std.testing.expectEqual(null, size.zoomed(1e30));
    try std.testing.expectEqual(null, size.zoomed(120));
    // Files may be larger than that
    const large: Size = .{ .width = 40000, .height = 30000 };
    try std.testing.expectEqual(large, large.zoomed(0).?);
    try std.testing.expectEqual(0.5, (Size{ .width = 450, .height = 300 }).zoomFrom(size));
    try std.testing.expectEqual(-0.5, (Size{ .width = 100, .height = 150 }).zoomFrom(.{ .width = 200, .height = 300 }));
}

test "a window for a picture that is too large" {
    const room: Size = .{ .width = 1000, .height = 800 };
    const size: Size = .{ .width = 1200, .height = 600 };
    try std.testing.expect(!size.fits(room));
    try std.testing.expectEqual(Size{ .width = 1000, .height = 600 }, size.cut(room));
}
