//! Which corner of a monitor a point is in.

const std = @import("std");

/// As in the settings, but there without `none`.
pub const Corner = enum(u8) { none, top_left, top_right, bottom_left, bottom_right };

pub const Monitor = struct {
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,

    /// The size of the corners is a setting, which can be any number.
    pub fn isIn(monitor: Monitor, corner: Corner, size: c_int, x: c_int, y: c_int) bool {
        const left = x <= monitor.x +% size;
        const right = x >= monitor.x +% monitor.width -% size;
        const top = y <= monitor.y +% size;
        const bottom = y >= monitor.y +% monitor.height -% size;
        return switch (corner) {
            .none => false,
            .top_left => left and top,
            .top_right => right and top,
            .bottom_left => left and bottom,
            .bottom_right => right and bottom,
        };
    }

    /// The first one, if they are so big that they overlap.
    pub fn cornerAt(monitor: Monitor, size: c_int, x: c_int, y: c_int) Corner {
        for ([_]Corner{ .top_left, .top_right, .bottom_left, .bottom_right }) |corner| {
            if (monitor.isIn(corner, size, x, y)) return corner;
        }
        return .none;
    }
};

test "corners" {
    const monitor: Monitor = .{ .x = 1000, .y = 100, .width = 800, .height = 600 };
    for ([_]struct { Corner, c_int, c_int }{
        .{ .top_left, 1000, 100 },
        .{ .top_left, 1002, 102 },
        .{ .none, 1003, 100 },
        .{ .none, 1000, 103 },
        .{ .none, 1797, 100 },
        .{ .top_right, 1798, 102 },
        .{ .bottom_left, 1002, 698 },
        .{ .none, 1002, 697 },
        .{ .bottom_right, 1799, 699 },
        .{ .none, 1400, 100 },
        .{ .none, 1400, 400 },
    }) |case| try std.testing.expectEqual(case[0], monitor.cornerAt(2, case[1], case[2]));
}

test "strange sizes" {
    const monitor: Monitor = .{ .x = 0, .y = 0, .width = 800, .height = 600 };
    try std.testing.expectEqual(.top_left, monitor.cornerAt(5000, 799, 599));
    try std.testing.expect(monitor.isIn(.bottom_right, 5000, 0, 0));
    try std.testing.expectEqual(.none, monitor.cornerAt(-1, 0, 0));
    _ = monitor.cornerAt(std.math.maxInt(c_int), 1, 1);
    _ = monitor.cornerAt(std.math.minInt(c_int), 1, 1);
}
