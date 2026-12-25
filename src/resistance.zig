//! A window that is moved stops for a while at the edges of others and of the screen, or
//! jumps to them. Knows nothing about windows; both directions work in the same way.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Rect = @import("freespace.zig").Rect;

/// Another window. The last pixel belongs to it.
pub const Other = struct { left: i64, top: i64, right: i64, bottom: i64 };

/// The part of the screen where windows should stay. The end does not belong to it.
pub const Area = struct { x1: i64, y1: i64, x2: i64, y2: i64 };

pub const Settings = struct {
    /// In pixels.
    distance: i64,
    /// Windows also jump to edges that they have not reached yet.
    attract: bool,
};

pub const Others = struct {
    x: Direction,
    y: Direction,

    pub fn init(gpa: Allocator, all: []const Other, own: Other) Allocator.Error!Others {
        const sections = try gpa.alloc(Section, all.len);
        defer gpa.free(sections);
        for (sections, all) |*section, other| section.* = horizontal(other);
        var x: Direction = try .init(gpa, sections, horizontal(own));
        errdefer x.deinit(gpa);
        for (sections, all) |*section, other| section.* = vertical(other);
        return .{ .x = x, .y = try .init(gpa, sections, vertical(own)) };
    }

    pub fn deinit(others: *Others, gpa: Allocator) void {
        others.x.deinit(gpa);
        others.y.deinit(gpa);
    }

    /// Call this before each move, with the old and the new place.
    pub fn update(others: *Others, from: Rect, x: i64, y: i64) void {
        if (!others.x.passes(from.x, x, from.w) and !others.y.passes(from.y, y, from.h)) return;
        others.x.count(from.x, from.w);
        others.y.count(from.y, from.h);
    }

    /// Where it stops when the user moves it from `rect` by `dx` and wants it at `x`.
    pub fn stopX(others: *const Others, rect: Rect, dx: i64, x: i64, area: Area, settings: Settings) ?i64 {
        return others.x.stop(.{
            .at = rect.x,
            .size = rect.w,
            .side = rect.y,
            .side_size = rect.h,
            .distance = dx,
            .wanted = x,
        }, area.x1, area.x2, settings);
    }

    pub fn stopY(others: *const Others, rect: Rect, dy: i64, y: i64, area: Area, settings: Settings) ?i64 {
        return others.y.stop(.{
            .at = rect.y,
            .size = rect.h,
            .side = rect.x,
            .side_size = rect.w,
            .distance = dy,
            .wanted = y,
        }, area.y1, area.y2, settings);
    }
};

/// What a window covers in the direction of the move, and across it.
const Section = struct { start: i64, end: i64, side_start: i64, side_end: i64 };

fn horizontal(other: Other) Section {
    return .{ .start = other.left, .end = other.right, .side_start = other.top, .side_end = other.bottom };
}

fn vertical(other: Other) Section {
    return .{ .start = other.top, .end = other.bottom, .side_start = other.left, .side_end = other.right };
}

const Move = struct {
    at: i64,
    size: i64,
    side: i64,
    side_size: i64,
    distance: i64,
    wanted: i64,

    /// They would touch.
    fn meets(move: Move, section: Section) bool {
        return move.side <= section.side_end and move.side + move.side_size >= section.side_start;
    }
};

const Direction = struct {
    /// The smallest end first.
    by_end: []Section,
    /// How many of them end before our window.
    before: usize,
    /// The largest start first.
    by_start: []Section,
    /// How many of them start after our window.
    after: usize,

    fn init(gpa: Allocator, sections: []const Section, own: Section) Allocator.Error!Direction {
        const by_end = try gpa.dupe(Section, sections);
        errdefer gpa.free(by_end);
        const by_start = try gpa.dupe(Section, sections);
        std.mem.sort(Section, by_end, {}, endsFirst);
        std.mem.sort(Section, by_start, {}, startsLast);

        var direction: Direction = .{ .by_end = by_end, .before = 0, .by_start = by_start, .after = 0 };
        for (by_end) |section| direction.before += @intFromBool(section.end <= own.start);
        for (by_start) |section| direction.after += @intFromBool(section.start >= own.end);
        return direction;
    }

    fn deinit(direction: *Direction, gpa: Allocator) void {
        gpa.free(direction.by_end);
        gpa.free(direction.by_start);
    }

    fn endsFirst(_: void, a: Section, b: Section) bool {
        return a.end < b.end;
    }

    fn startsLast(_: void, a: Section, b: Section) bool {
        return a.start > b.start;
    }

    /// Whether it gets to the other side of an edge.
    fn passes(direction: *const Direction, from: i64, to: i64, size: i64) bool {
        const by_end = direction.by_end;
        const before = direction.before;
        const by_start = direction.by_start;
        const after = direction.after;
        if (to < from) {
            return (before > 0 and to < by_end[before - 1].end) or (after < by_start.len and to + size <= by_start[after].start);
        } else if (to > from) {
            return (after > 0 and to + size > by_start[after - 1].start) or (before < by_end.len and to >= by_end[before].end);
        }
        return false;
    }

    /// Right at the first edge, nothing changes.
    fn count(direction: *Direction, at: i64, size: i64) void {
        var before: usize = 0;
        for (direction.by_end) |section| before += @intFromBool(section.end < at);
        if (before > 0 or at < direction.by_end[0].end) direction.before = before;
        var after: usize = 0;
        for (direction.by_start) |section| after += @intFromBool(section.start > at + size);
        if (after > 0 or at + size > direction.by_start[0].start) direction.after = after;
    }

    fn stop(direction: *const Direction, move: Move, start: i64, end: i64, settings: Settings) ?i64 {
        const distance = settings.distance;
        const attract = settings.attract;
        if (distance <= 0) return null;

        // The edges that its start can stop at, and those for its end
        var start_back = start;
        var start_ahead = end + distance;
        var end_back = start - distance;
        var end_ahead = end;

        var i = direction.before;
        while (i > 0) {
            i -= 1;
            const other = direction.by_end[i];
            if (!move.meets(other)) continue;
            if (attract or (move.at < other.end + 2 and move.distance < 0)) start_back = other.end + 1;
            break;
        }
        i = direction.after;
        while (i > 0) {
            i -= 1;
            const other = direction.by_start[i];
            if (!move.meets(other)) continue;
            if (attract or (move.at + move.size > other.start - 1 and move.distance > 0)) end_ahead = other.start;
            break;
        }
        if (attract) {
            for (direction.by_end[direction.before..]) |other| if (move.meets(other)) {
                start_ahead = other.end + 1;
                break;
            };
            for (direction.by_start[direction.after..]) |other| if (move.meets(other)) {
                end_back = other.start;
                break;
            };
        }

        // The end wins if both could stop
        var result: ?i64 = null;
        const at = move.wanted;
        if (at - start_back < start_ahead - at) {
            const holds = move.distance < 0 and at <= start_back and at >= start_back - distance;
            if (holds or (attract and isNear(at, start_back, distance))) result = start_back;
        } else if (attract and isNear(at, start_ahead, distance)) {
            result = start_ahead;
        }
        const at_end = at + move.size;
        if (at_end - end_back < end_ahead - at_end) {
            if (attract and isNear(at_end, end_back, distance)) result = end_back - move.size;
        } else {
            const holds = move.distance > 0 and at_end >= end_ahead and at_end <= end_ahead + distance;
            if (holds or (attract and isNear(at_end, end_ahead, distance))) result = end_ahead - move.size;
        }
        return result;
    }
};

fn isNear(a: i64, b: i64, distance: i64) bool {
    return a <= b + distance and a >= b - distance;
}

const screen: Area = .{ .x1 = 0, .y1 = 0, .x2 = 1000, .y2 = 800 };

fn testOthers(all: []const Other, rect: Rect) !Others {
    return .init(std.testing.allocator, all, .{ .left = rect.x, .top = rect.y, .right = rect.x + rect.w - 1, .bottom = rect.y + rect.h - 1 });
}

test "stops at the edge of the screen" {
    const rect: Rect = .{ .x = 5, .y = 100, .w = 200, .h = 100 };
    var others = try testOthers(&.{}, rect);
    defer others.deinit(std.testing.allocator);
    const settings: Settings = .{ .distance = 20, .attract = false };
    try std.testing.expectEqual(0, others.stopX(rect, -10, -5, screen, settings));
    try std.testing.expectEqual(0, others.stopX(rect, -10, -20, screen, settings));
    try std.testing.expectEqual(null, others.stopX(rect, -10, -21, screen, settings));
    // Not from outside
    try std.testing.expectEqual(null, others.stopX(rect, 10, -5, screen, settings));
    try std.testing.expectEqual(800, others.stopX(rect, 10, 810, screen, settings));
    try std.testing.expectEqual(700, others.stopY(rect, 10, 705, screen, settings));
    try std.testing.expectEqual(null, others.stopX(rect, -10, -5, screen, .{ .distance = 0, .attract = false }));
}

test "stops at other windows" {
    const gpa = std.testing.allocator;
    const rect: Rect = .{ .x = 300, .y = 100, .w = 200, .h = 100 };
    const settings: Settings = .{ .distance = 20, .attract = false };
    var others = try testOthers(&.{
        .{ .left = 600, .top = 150, .right = 699, .bottom = 249 },
        .{ .left = 100, .top = 150, .right = 199, .bottom = 249 },
        // Not in its way
        .{ .left = 520, .top = 400, .right = 619, .bottom = 499 },
    }, rect);
    defer others.deinit(gpa);
    try std.testing.expectEqual(1, others.x.before);
    try std.testing.expectEqual(2, others.x.after);

    var near = rect;
    near.x = 400;
    try std.testing.expectEqual(400, others.stopX(near, 10, 410, screen, settings));
    try std.testing.expectEqual(null, others.stopX(near, 10, 421, screen, settings));
    near.x = 200;
    try std.testing.expectEqual(200, others.stopX(near, -10, 190, screen, settings));

    // Only with attraction before it gets there
    try std.testing.expectEqual(null, others.stopX(rect, 10, 390, screen, settings));
    try std.testing.expectEqual(400, others.stopX(rect, 10, 390, screen, .{ .distance = 20, .attract = true }));
}

test "counts the edges that it has passed" {
    const gpa = std.testing.allocator;
    var rect: Rect = .{ .x = 300, .y = 100, .w = 200, .h = 100 };
    var others = try testOthers(&.{.{ .left = 600, .top = 100, .right = 699, .bottom = 199 }}, rect);
    defer others.deinit(gpa);
    try std.testing.expectEqual(1, others.x.after);
    others.update(rect, 450, 100);
    // It was not there yet
    try std.testing.expectEqual(1, others.x.after);
    rect.x = 450;
    others.update(rect, 460, 100);
    try std.testing.expectEqual(0, others.x.after);
    rect.x = 750;
    others.update(rect, 760, 100);
    try std.testing.expectEqual(1, others.x.before);
}
