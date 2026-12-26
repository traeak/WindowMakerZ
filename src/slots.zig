//! Which places for icons are free around the dock, the clip and in a drawer. Places are
//! counted in icons from the main one. Nothing here needs the screen itself.

const std = @import("std");
const testing = std.testing;

pub const Place = struct {
    x: c_int,
    y: c_int,

    fn isIn(place: Place, taken: []const Place) bool {
        for (taken) |other| if (std.meta.eql(place, other)) return true;
        return false;
    }
};

/// The clip in a corner of the screen has free places on two sides.
pub const Corner = struct {
    /// Else to the left
    to_right: bool,
    /// Else above
    down: bool,

    /// The last position is that of an icon in the opposite corner.
    pub fn at(x: c_int, y: c_int, last_x: c_int, last_y: c_int) ?Corner {
        if (x < 1 and y < 1) return .{ .to_right = true, .down = true };
        if (x < 1 and y >= last_y) return .{ .to_right = true, .down = false };
        if (x >= last_x and y >= last_y) return .{ .to_right = false, .down = false };
        if (x >= last_x and y < 1) return .{ .to_right = false, .down = true };
        return null;
    }

    /// Along the border of the screen, with room for so many icons.
    pub fn freePlace(corner: Corner, taken: []const Place, columns: c_int, rows: c_int) ?Place {
        var i: c_int = 1;
        while (i < @max(columns, rows)) : (i += 1) {
            const below: Place = .{ .x = 0, .y = if (corner.down) i else -i };
            if (i < rows and !below.isIn(taken)) return below;
            const beside: Place = .{ .x = if (corner.to_right) i else -i, .y = 0 };
            if (i < columns and !beside.isIn(taken)) return beside;
        }
        return null;
    }
};

/// The closest one in rings around the main icon, so that no holes are left. Not all of them
/// may be on the screen, so there are more than so many icons need.
pub fn freePlaceAround(taken: []const Place, max_icons: c_int, context: anytype) ?Place {
    var side: c_int = 0;
    while (side * side < max_icons) side += 1;
    const last_ring = side - 1;

    // This one also stands for all that are further away
    const farthest: Place = .{ .x = -last_ring, .y = -last_ring };
    const some_outside = for (taken) |place| {
        if (@max(@abs(place.x), @abs(place.y)) > last_ring) break true;
    } else false;

    var ring: c_int = 1;
    while (ring <= last_ring) : (ring += 1) {
        var i = 1 - ring;
        while (i < ring) : (i += 1) for ([_]Place{ .{ .x = -ring, .y = i }, .{ .x = ring, .y = i } }) |place| {
            if (!place.isIn(taken) and context.isOnScreen(place)) return place;
        };
        i = -ring;
        while (i <= ring) : (i += 1) for ([_]Place{ .{ .x = i, .y = -ring }, .{ .x = i, .y = ring } }) |place| {
            if (some_outside and std.meta.eql(place, farthest)) continue;
            if (!place.isIn(taken) and context.isOnScreen(place)) return place;
        };
    }
    return null;
}

/// The closest free row, at most so many away. Looks below first, or above.
pub fn closestRow(row: c_int, farthest: c_int, below_first: bool, context: anytype) ?c_int {
    var distance: c_int = 0;
    while (distance <= farthest) : (distance += 1) {
        const offset = if (below_first) distance else -distance;
        if (context.isFree(row + offset)) return row + offset;
        if (context.isFree(row - offset)) return row - offset;
    }
    return null;
}

/// The icons of a drawer have the columns 1 to count, or -1 to -count, but for one. This is it.
pub fn missingColumn(count: c_int, to_left: bool, sum_of_others: c_int) c_int {
    const sum = @divExact(count * (count + 1), 2);
    return (if (to_left) -sum else sum) - sum_of_others;
}

const Everywhere = struct {
    fn isOnScreen(_: Everywhere, _: Place) bool {
        return true;
    }
};

test "corners" {
    try testing.expectEqual(Corner{ .to_right = true, .down = true }, Corner.at(0, 0, 100, 100).?);
    try testing.expectEqual(Corner{ .to_right = true, .down = false }, Corner.at(-5, 100, 100, 100).?);
    try testing.expectEqual(Corner{ .to_right = false, .down = true }, Corner.at(100, 0, 100, 100).?);
    try testing.expectEqual(Corner{ .to_right = false, .down = false }, Corner.at(120, 100, 100, 100).?);
    try testing.expectEqual(null, Corner.at(50, 0, 100, 100));
    try testing.expectEqual(null, Corner.at(1, 1, 100, 100));
    // The screen has only one row
    try testing.expectEqual(Corner{ .to_right = false, .down = false }, Corner.at(100, 0, 100, 0).?);
}

test "along the border" {
    const corner: Corner = .{ .to_right = false, .down = true };
    try testing.expectEqual(Place{ .x = 0, .y = 1 }, corner.freePlace(&.{}, 4, 3).?);
    try testing.expectEqual(Place{ .x = -1, .y = 0 }, corner.freePlace(&.{ .{ .x = 0, .y = 1 }, .{ .x = 1, .y = 0 } }, 4, 3).?);
    const taken = [_]Place{ .{ .x = 0, .y = 1 }, .{ .x = 0, .y = 2 }, .{ .x = -1, .y = 0 }, .{ .x = -2, .y = 0 } };
    try testing.expectEqual(Place{ .x = -3, .y = 0 }, corner.freePlace(&taken, 4, 3).?);
    try testing.expectEqual(null, corner.freePlace(&taken, 3, 3));
    try testing.expectEqual(null, corner.freePlace(&.{}, 1, 1));
}

test "in rings" {
    const everywhere: Everywhere = .{};
    try testing.expectEqual(Place{ .x = -1, .y = 0 }, freePlaceAround(&.{.{ .x = 0, .y = 0 }}, 32, everywhere).?);
    try testing.expectEqual(null, freePlaceAround(&.{}, 1, everywhere));

    // All of them, the inner ones first
    var taken: std.ArrayList(Place) = .empty;
    defer taken.deinit(testing.allocator);
    try taken.append(testing.allocator, .{ .x = 0, .y = 0 });
    while (freePlaceAround(taken.items, 9, everywhere)) |place| {
        const ring = @max(@abs(place.x), @abs(place.y));
        const inner = (2 * ring - 1) * (2 * ring - 1);
        try testing.expect(taken.items.len >= inner and taken.items.len < inner + 8 * ring);
        try taken.append(testing.allocator, place);
    }
    try testing.expectEqual(5 * 5, taken.items.len);
}

test "one that is far away takes a corner" {
    const taken = [_]Place{ .{ .x = 9, .y = 0 }, .{ .x = -1, .y = 0 }, .{ .x = 1, .y = 0 } };
    try testing.expectEqual(Place{ .x = -1, .y = 1 }, freePlaceAround(&taken, 4, Everywhere{}).?);
    try testing.expectEqual(Place{ .x = -1, .y = -1 }, freePlaceAround(taken[1..], 4, Everywhere{}).?);
}

test closestRow {
    const Rows = struct {
        first: c_int,
        last: c_int,
        fn isFree(rows: @This(), row: c_int) bool {
            return row < rows.first or row > rows.last;
        }
    };
    try testing.expectEqual(5, closestRow(5, 3, true, Rows{ .first = 6, .last = 8 }).?);
    try testing.expectEqual(6, closestRow(5, 3, true, Rows{ .first = 5, .last = 5 }).?);
    try testing.expectEqual(4, closestRow(5, 3, false, Rows{ .first = 5, .last = 5 }).?);
    try testing.expectEqual(2, closestRow(5, 3, true, Rows{ .first = 3, .last = 9 }).?);
    try testing.expectEqual(null, closestRow(5, 3, true, Rows{ .first = 2, .last = 8 }));
}

test missingColumn {
    try testing.expectEqual(2, missingColumn(4, false, 1 + 3 + 4));
    try testing.expectEqual(-4, missingColumn(4, true, -1 - 2 - 3));
    try testing.expectEqual(1, missingColumn(1, false, 0));
}
