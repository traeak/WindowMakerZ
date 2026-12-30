//! Which monitor something is on. Knows nothing about windows, and does not ask the X
//! server; see xinerama.zig for that.

const std = @import("std");
const c = @import("c");
const freespace = @import("freespace.zig");
const geometry = @import("geometry.zig");
const Rect = freespace.Rect;
const Point = freespace.Point;

pub fn rectOf(head: geometry.Rect) Rect {
    return .{ .x = head.pos.x, .y = head.pos.y, .w = head.size.width, .h = head.size.height };
}

pub const Cover = struct {
    /// The one that has most of the rectangle. Null if it is on none of them.
    best: ?usize = null,
    /// It is on more than one.
    multiple: bool = false,
    /// A part of it is on none of them.
    partial: bool = false,
};

pub fn cover(heads: []const geometry.Rect, rect: Rect) Cover {
    var result: Cover = .{};
    var most: i64 = 0;
    var total: i64 = 0;
    for (heads, 0..) |head, i| {
        const area = freespace.commonArea(rect, rectOf(head));
        if (area == 0) continue;
        total += area;
        if (result.best != null) result.multiple = true;
        if (area <= most) continue;
        most = area;
        result.best = i;
    }
    result.partial = result.best != null and total != rect.w * rect.h;
    return result;
}

pub fn at(heads: []const geometry.Rect, point: Point) ?usize {
    for (heads, 0..) |head, i| {
        const rect = rectOf(head);
        if (point.x >= rect.x and point.x < rect.x + rect.w and point.y >= rect.y and point.y < rect.y + rect.h) return i;
    }
    return null;
}

pub const Direction = enum { left, right, up, down };

/// The closest one in that direction. `from` is the place of the current one.
pub fn next(heads: []const geometry.Rect, current: usize, from: Rect, direction: Direction) ?usize {
    var nearest: ?usize = null;
    var shortest: i64 = 0;
    for (heads, 0..) |head, i| {
        if (i == current) continue;
        const distance = distanceTo(from, rectOf(head), direction) orelse continue;
        if (distance == 0) return i;
        if (nearest == null or distance <= shortest) {
            shortest = distance;
            nearest = i;
        }
    }
    return nearest;
}

/// Null if it is not in that direction.
fn distanceTo(from: Rect, to: Rect, direction: Direction) ?i64 {
    // The second part is how far they are shifted
    return switch (direction) {
        .left => if (to.x < from.x) gap(to.x + to.w, from.x) + gap(to.y, from.y) else null,
        .right => if (to.x > from.x) gap(from.x + from.w, to.x) + gap(to.y, from.y) else null,
        .up => if (to.y < from.y) gap(to.y + to.h, from.y) + gap(to.x, from.x) else null,
        .down => if (to.y > from.y) gap(from.y + from.h, to.y) + gap(to.x, from.x) else null,
    };
}

fn gap(a: i64, b: i64) i64 {
    return @intCast(@abs(a - b));
}

/// The smallest rectangle that has both in it.
pub fn around(a: Rect, b: Rect) Rect {
    const x = @min(a.x, b.x);
    const y = @min(a.y, b.y);
    return .{ .x = x, .y = y, .w = @max(a.x + a.w, b.x + b.w) - x, .h = @max(a.y + a.h, b.y + b.h) - y };
}

fn testHead(x: c_int, y: c_int, w: c_uint, h: c_uint) geometry.Rect {
    return .{ .pos = .{ .x = x, .y = y }, .size = .{ .width = w, .height = h } };
}

fn testNext(heads: []const geometry.Rect, current: usize, direction: Direction) ?usize {
    return next(heads, current, rectOf(heads[current]), direction);
}

test "cover" {
    const heads = [_]geometry.Rect{ testHead(0, 0, 100, 100), testHead(100, 0, 100, 50) };
    try std.testing.expectEqual(Cover{ .best = 0 }, cover(&heads, .{ .x = 10, .y = 10, .w = 20, .h = 20 }));
    try std.testing.expectEqual(Cover{ .best = 1, .multiple = true }, cover(&heads, .{ .x = 90, .y = 10, .w = 40, .h = 20 }));
    try std.testing.expectEqual(Cover{ .best = 0, .multiple = true }, cover(&heads, .{ .x = 70, .y = 10, .w = 40, .h = 20 }));
    try std.testing.expectEqual(Cover{ .best = 1, .partial = true }, cover(&heads, .{ .x = 150, .y = 40, .w = 20, .h = 20 }));
    try std.testing.expectEqual(Cover{}, cover(&heads, .{ .x = 150, .y = 60, .w = 20, .h = 20 }));
}

test "at" {
    const heads = [_]geometry.Rect{ testHead(0, 0, 100, 100), testHead(100, 0, 100, 50) };
    try std.testing.expectEqual(0, at(&heads, .{ .x = 99, .y = 99 }));
    try std.testing.expectEqual(1, at(&heads, .{ .x = 100, .y = 0 }));
    try std.testing.expectEqual(null, at(&heads, .{ .x = 100, .y = 50 }));
    try std.testing.expectEqual(null, at(&heads, .{ .x = -1, .y = 0 }));
}

test "next" {
    const heads = [_]geometry.Rect{ testHead(0, 0, 100, 100), testHead(100, 0, 100, 100) };
    try std.testing.expectEqual(1, testNext(&heads, 0, .right));
    try std.testing.expectEqual(0, testNext(&heads, 1, .left));
    try std.testing.expectEqual(null, testNext(&heads, 0, .left));
    try std.testing.expectEqual(null, testNext(&heads, 0, .down));
}

test "next in a square" {
    const heads = [_]geometry.Rect{ testHead(0, 0, 100, 100), testHead(100, 0, 100, 100), testHead(0, 100, 100, 100), testHead(100, 100, 100, 100) };
    try std.testing.expectEqual(1, testNext(&heads, 0, .right));
    try std.testing.expectEqual(3, testNext(&heads, 2, .right));
    try std.testing.expectEqual(2, testNext(&heads, 3, .left));
    try std.testing.expectEqual(1, testNext(&heads, 3, .up));
    try std.testing.expectEqual(3, testNext(&heads, 1, .down));
}

test "next with one on the other side" {
    // They are not at the same height
    const heads = [_]geometry.Rect{ testHead(100, 0, 100, 100), testHead(200, 30, 100, 100), testHead(0, 0, 100, 100) };
    try std.testing.expectEqual(1, testNext(&heads, 0, .right));
    try std.testing.expectEqual(2, testNext(&heads, 0, .left));
}

test "around" {
    const a: Rect = .{ .x = 0, .y = 10, .w = 10, .h = 10 };
    const b: Rect = .{ .x = 20, .y = 0, .w = 5, .h = 15 };
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 25, .h = 20 }, around(a, b));
    try std.testing.expectEqual(around(a, b), around(b, a));
}
