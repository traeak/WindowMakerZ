//! Finds a place for a rectangle between others. Knows nothing about windows.

const std = @import("std");

pub const Rect = struct {
    x: i64,
    y: i64,
    w: i64,
    h: i64,
};

pub const Size = struct { w: i64, h: i64 };
pub const Point = struct { x: i64, y: i64 };

/// Where the rectangle may be. The end is not part of it.
pub const Area = struct {
    x1: i64,
    y1: i64,
    x2: i64,
    y2: i64,
};

/// The distance between the places that are tried.
const step = 8;

/// What two sections of a line have in common.
pub fn commonLength(start1: i64, length1: i64, start2: i64, length2: i64) i64 {
    return @max(0, @min(start1 + length1, start2 + length2) - @max(start1, start2));
}

pub fn commonArea(a: Rect, b: Rect) i64 {
    return commonLength(a.x, a.w, b.x, b.w) * commonLength(a.y, a.h, b.y, b.h);
}

pub fn isFree(rect: Rect, others: []const Rect) bool {
    for (others) |other| if (commonArea(rect, other) > 0) return false;
    return true;
}

/// Null if it does not fit.
pub fn center(area: Area, size: Size) ?Point {
    if (size.w > area.x2 - area.x1 or size.h > area.y2 - area.y1) return null;
    return .{ .x = @divTrunc(area.x1 + area.x2 - size.w, 2), .y = @divTrunc(area.y1 + area.y2 - size.h, 2) };
}

/// The first free place, row by row.
pub fn firstFree(area: Area, size: Size, others: []const Rect) ?Point {
    var y = area.y1;
    while (y + size.h < area.y2) : (y += step) {
        var x = area.x1;
        while (x + size.w < area.x2) : (x += step) {
            if (isFree(.{ .x = x, .y = y, .w = size.w, .h = size.h }, others)) return .{ .x = x, .y = y };
        }
    }
    return null;
}

/// The place where the least of the others gets covered.
pub fn leastCovering(area: Area, size: Size, others: []const Rect) Point {
    var best: Best = .{ .size = size, .others = others, .place = .{ .x = area.x1, .y = area.y1 } };
    var y = area.y1;
    while (y + size.h < area.y2) : (y += step) {
        var x = area.x1;
        while (x + size.w < area.x2) : (x += step) best.offer(.{ .x = x, .y = y });
    }

    // And now all places near that one
    const found = best.place;
    const x2 = @min(found.x + step, area.x2 - size.w);
    const y2 = @min(found.y + step, area.y2 - size.h);
    var x = @max(found.x - step + 1, area.x1);
    while (x < x2) : (x += 1) {
        y = @max(found.y - step + 1, area.y1);
        while (y < y2) : (y += 1) best.offer(.{ .x = x, .y = y });
    }
    return best.place;
}

const Best = struct {
    size: Size,
    others: []const Rect,
    place: Point,
    covered: i64 = std.math.maxInt(i64),

    fn offer(best: *Best, place: Point) void {
        // Nothing can be better than that
        if (best.covered == 0) return;
        const rect: Rect = .{ .x = place.x, .y = place.y, .w = best.size.w, .h = best.size.h };
        var covered: i64 = 0;
        for (best.others) |other| covered += commonArea(rect, other);
        if (covered >= best.covered) return;
        best.covered = covered;
        best.place = place;
    }
};

const expectEqual = std.testing.expectEqual;
const screen: Area = .{ .x1 = 0, .y1 = 0, .x2 = 800, .y2 = 600 };

/// Where to move something so that it can be seen, in one direction. Null if enough of
/// it is between `start` and `end`. If not, half of it will be, or all if it is small.
pub fn visible(at: c_int, size: c_int, start: c_int, end: c_int) ?c_int {
    const enough = 10;
    const is_small = size <= 2 * enough;
    if (at +% size < start +% @min(size, enough)) return if (is_small) start else start -% @divTrunc(size, 2);
    if (at >= end -% enough) return end -% (if (is_small) 2 * enough else @divTrunc(size, 2)) -% 1;
    return null;
}

/// Where to move something so that all of it is inside. Null if it is.
pub fn inside(at: c_int, size: c_int, start: c_int, end: c_int) ?c_int {
    if (at < start) return start;
    if (at +% size > end) return end -% size;
    return null;
}

test "what is common" {
    try expectEqual(5, commonLength(0, 10, 5, 10));
    try expectEqual(5, commonLength(5, 10, 0, 10));
    try expectEqual(3, commonLength(0, 10, 5, 3));
    try expectEqual(0, commonLength(0, 10, 10, 3));
    try expectEqual(0, commonLength(-20, 10, 10, 3));
    try expectEqual(50, commonArea(.{ .x = 0, .y = 0, .w = 10, .h = 10 }, .{ .x = 5, .y = -5, .w = 10, .h = 15 }));
}

test "center" {
    try expectEqual(Point{ .x = 300, .y = 250 }, center(screen, .{ .w = 200, .h = 100 }));
    try expectEqual(Point{ .x = 0, .y = 0 }, center(screen, .{ .w = 800, .h = 600 }));
    try expectEqual(null, center(screen, .{ .w = 801, .h = 100 }));
}

test "the first free place" {
    const size: Size = .{ .w = 200, .h = 100 };
    try expectEqual(Point{ .x = 0, .y = 0 }, firstFree(screen, size, &.{}));
    const others = [_]Rect{.{ .x = 0, .y = 0, .w = 400, .h = 300 }};
    try expectEqual(Point{ .x = 400, .y = 0 }, firstFree(screen, size, &others));
    const wide = [_]Rect{.{ .x = 0, .y = 0, .w = 700, .h = 300 }};
    try expectEqual(Point{ .x = 0, .y = 304 }, firstFree(screen, size, &wide));
    try expectEqual(null, firstFree(screen, size, &.{.{ .x = 0, .y = 0, .w = 800, .h = 600 }}));
    try expectEqual(null, firstFree(screen, .{ .w = 900, .h = 100 }, &.{}));
}

test "the least covering place" {
    const size: Size = .{ .w = 200, .h = 100 };
    try expectEqual(Point{ .x = 0, .y = 0 }, leastCovering(screen, size, &.{}));
    // Not on a step
    const others = [_]Rect{ .{ .x = 0, .y = 0, .w = 595, .h = 600 }, .{ .x = 795, .y = 0, .w = 5, .h = 600 } };
    try expectEqual(Point{ .x = 595, .y = 0 }, leastCovering(screen, size, &others));
    // It does not fit
    try expectEqual(Point{ .x = 0, .y = 0 }, leastCovering(screen, .{ .w = 900, .h = 100 }, &.{}));
}

test visible {
    try expectEqual(null, visible(0, 8, 0, 1000));
    try expectEqual(0, visible(-1, 8, 0, 1000));
    try expectEqual(0, visible(-11, 20, 0, 1000));
    try expectEqual(null, visible(-10, 20, 0, 1000));
    try expectEqual(-50, visible(-91, 100, 0, 1000));
    try expectEqual(null, visible(-90, 100, 0, 1000));
    try expectEqual(null, visible(989, 100, 0, 1000));
    try expectEqual(949, visible(990, 100, 0, 1000));
    try expectEqual(979, visible(990, 8, 0, 1000));
}

test inside {
    try expectEqual(0, inside(-5, 64, 0, 1000));
    try expectEqual(null, inside(0, 64, 0, 1000));
    try expectEqual(null, inside(936, 64, 0, 1000));
    try expectEqual(936, inside(937, 64, 0, 1000));
}
