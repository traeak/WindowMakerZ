//! How a picture gets the size of a monitor.

const std = @import("std");

pub const Fit = enum { center, scale, inside, fill, tile };

/// The part of the picture that is visible.
pub const Span = struct {
    from: c_int,
    to: c_int,
    length: c_int,

    pub fn center(length: c_int, room: c_int) Span {
        return if (length < room)
            .{ .from = 0, .to = @divTrunc(room - length, 2), .length = length }
        else
            .{ .from = @divTrunc(length - room, 2), .to = 0, .length = room };
    }
};

pub fn scaledSize(fit: Fit, size: [2]c_int, area: [2]c_int) [2]c_int {
    const width: i64, const height: i64 = size;
    const is_wider = width * area[1] > height * area[0];
    const to_width = switch (fit) {
        .center, .tile => return size,
        .scale => return .{ @max(area[0], 1), @max(area[1], 1) },
        .inside => is_wider,
        .fill => !is_wider,
    };
    return if (to_width)
        .{ side(area[0]), side(@divTrunc(area[0] * height, width)) }
    else
        .{ side(@divTrunc(area[1] * width, height)), side(area[1]) };
}

/// Very flat pictures still have one row, or one column.
fn side(length: i64) c_int {
    return @intCast(std.math.clamp(length, 1, std.math.maxInt(c_int)));
}

test scaledSize {
    const expect = std.testing.expectEqual;
    try expect([2]c_int{ 300, 200 }, scaledSize(.center, .{ 300, 200 }, .{ 100, 100 }));
    try expect([2]c_int{ 100, 50 }, scaledSize(.scale, .{ 300, 200 }, .{ 100, 50 }));
    try expect([2]c_int{ 75, 50 }, scaledSize(.inside, .{ 300, 200 }, .{ 100, 50 }));
    try expect([2]c_int{ 100, 66 }, scaledSize(.fill, .{ 300, 200 }, .{ 100, 50 }));
    try expect([2]c_int{ 100, 1 }, scaledSize(.inside, .{ 3000, 1 }, .{ 100, 50 }));
    try expect([2]c_int{ 1, 50 }, scaledSize(.inside, .{ 1, 3000 }, .{ 100, 50 }));
    try expect([2]c_int{ std.math.maxInt(c_int), 40000 }, scaledSize(.fill, .{ 60000, 1 }, .{ 40000, 40000 }));
}

test Span {
    const expect = std.testing.expectEqual;
    try expect(Span{ .from = 0, .to = 2, .length = 5 }, Span.center(5, 10));
    try expect(Span{ .from = 2, .to = 0, .length = 5 }, Span.center(10, 5));
    try expect(Span{ .from = 0, .to = 0, .length = 5 }, Span.center(5, 5));
}
