//! Which part of the screen is magnified.

const std = @import("std");

/// The magnified pixels that are needed to fill the size, also if the last one is cut.
pub fn partsIn(size: c_int, factor: c_int) c_int {
    return @divTrunc(size + factor - 1, factor);
}

pub const Size = struct { width: c_int, height: c_int };

/// The part that is on the screen.
pub const Area = struct {
    /// On the screen
    x: c_int,
    y: c_int,
    size: Size,
    /// Where it begins in the picture
    left: c_int,
    top: c_int,

    /// Around a point. Nothing if the whole picture is outside.
    pub fn around(x: c_int, y: c_int, picture: Size, screen: Size) ?Area {
        const horizontal: Span = .around(x, picture.width, screen.width);
        const vertical: Span = .around(y, picture.height, screen.height);
        if (horizontal.length <= 0 or vertical.length <= 0) return null;
        return .{
            .x = horizontal.start,
            .y = vertical.start,
            .size = .{ .width = horizontal.length, .height = vertical.length },
            .left = horizontal.skipped,
            .top = vertical.skipped,
        };
    }
};

const Span = struct {
    start: c_int,
    length: c_int,
    skipped: c_int,

    fn around(point: c_int, length: c_int, end: c_int) Span {
        const first = point - @divTrunc(length, 2);
        const start = @max(first, 0);
        return .{ .start = start, .length = @min(first + length, end) - start, .skipped = start - first };
    }
};

test partsIn {
    try std.testing.expectEqual(150, partsIn(300, 2));
    try std.testing.expectEqual(43, partsIn(300, 7));
    try std.testing.expectEqual(1, partsIn(1, 9));
}

test "Area.around" {
    const screen: Size = .{ .width = 800, .height = 600 };
    const picture: Size = .{ .width = 75, .height = 50 };
    const cases = [_]struct { c_int, c_int, ?Area }{
        .{ 400, 300, .{ .x = 363, .y = 275, .size = picture, .left = 0, .top = 0 } },
        .{ 0, 0, .{ .x = 0, .y = 0, .size = .{ .width = 38, .height = 25 }, .left = 37, .top = 25 } },
        .{ 799, 599, .{ .x = 762, .y = 574, .size = .{ .width = 38, .height = 26 }, .left = 0, .top = 0 } },
        .{ 836, 300, .{ .x = 799, .y = 275, .size = .{ .width = 1, .height = 50 }, .left = 0, .top = 0 } },
        .{ 837, 300, null },
        .{ 400, 625, null },
        .{ -38, 300, null },
    };
    for (cases) |case| {
        const x, const y, const wanted = case;
        try std.testing.expectEqual(wanted, Area.around(x, y, picture, screen));
    }
    // More than the whole screen
    const all = Area.around(5, 5, .{ .width = 100, .height = 100 }, .{ .width = 10, .height = 10 }).?;
    try std.testing.expectEqual(Area{ .x = 0, .y = 0, .size = .{ .width = 10, .height = 10 }, .left = 45, .top = 45 }, all);
}
