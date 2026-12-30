//! All windows of a screen from top to bottom. Each level has a list of its windows
//! (see stack.zig); here are the levels that have some, with the top window of each.

const std = @import("std");
const stack = @import("stack.zig");
const x11_window_zig = @import("x11/window.zig");
const screens = @import("screen.zig");
const Core = x11_window_zig.Core;

pub const Levels = struct {
    /// The lowest level is the first.
    entries: std.ArrayList(Entry) = .empty,

    pub const Entry = struct {
        level: c_int,
        top: *Core,

        fn order(level: c_int, entry: Entry) std.math.Order {
            return std.math.order(level, entry.level);
        }
    };

    pub fn of(screen: *const screens.Screen) *Levels {
        return @ptrCast(@alignCast(screen.levels));
    }

    /// The top window of a level.
    pub fn top(levels: *const Levels, level: c_int) ?*Core {
        return levels.entries.items[levels.find(level) orelse return null].top;
    }

    /// A level without windows has none.
    pub fn setTop(levels: *Levels, gpa: std.mem.Allocator, level: c_int, core: ?*Core) !void {
        const found = levels.find(level);
        if (core) |new| {
            if (found) |i| {
                levels.entries.items[i].top = new;
            } else {
                const place = std.sort.lowerBound(Entry, levels.entries.items, level, Entry.order);
                try levels.entries.insert(gpa, place, .{ .level = level, .top = new });
            }
        } else if (found) |i| _ = levels.entries.orderedRemove(i);
    }

    /// The top window of the next level that has windows.
    pub fn topAbove(levels: *const Levels, level: c_int) ?*Core {
        const next = std.sort.upperBound(Entry, levels.entries.items, level, Entry.order);
        return if (next < levels.entries.items.len) levels.entries.items[next].top else null;
    }

    /// The order must not change meanwhile.
    pub fn fromTop(levels: *const Levels) FromTop {
        return .{ .entries = levels.entries.items };
    }

    fn find(levels: *const Levels, level: c_int) ?usize {
        return std.sort.binarySearch(Entry, levels.entries.items, level, Entry.order);
    }
};

const FromTop = struct {
    /// Those that are still to come.
    entries: []const Levels.Entry,
    core: ?*Core = null,

    pub fn next(it: *FromTop) ?*Core {
        if (it.core) |last| it.core = stack.under(last);
        if (it.core == null) {
            if (it.entries.len == 0) return null;
            it.core = it.entries[it.entries.len - 1].top;
            it.entries = it.entries[0 .. it.entries.len - 1];
        }
        return it.core;
    }
};

const testing = std.testing;

test Levels {
    const gpa = testing.allocator;
    var stackings: [4]x11_window_zig.Stacking = @splat(std.mem.zeroes(x11_window_zig.Stacking));
    var cores: [4]Core = @splat(std.mem.zeroes(Core));
    for (&cores, &stackings) |*core, *stacking| core.stacking = stacking;

    var levels: Levels = .{};
    defer levels.entries.deinit(gpa);
    var none = levels.fromTop();
    try testing.expectEqual(null, none.next());
    try testing.expectEqual(null, levels.topAbove(-5));

    // Two in level 0
    stack.insertUnder(&cores[2], &cores[1]);
    try levels.setTop(gpa, 0, &cores[2]);
    try levels.setTop(gpa, 3, &cores[0]);
    try levels.setTop(gpa, -1000, &cores[3]);
    try levels.setTop(gpa, 0, &cores[1]);
    try levels.setTop(gpa, 7, null);

    try testing.expectEqual(&cores[1], levels.top(0));
    try testing.expectEqual(null, levels.top(1));
    try testing.expectEqual(&cores[0], levels.topAbove(0));
    try testing.expectEqual(&cores[1], levels.topAbove(-1000));
    try testing.expectEqual(null, levels.topAbove(3));

    var it = levels.fromTop();
    for (&cores) |*core| try testing.expectEqual(core, it.next());
    try testing.expectEqual(null, it.next());
    try testing.expectEqual(null, it.next());

    try levels.setTop(gpa, 0, null);
    try testing.expectEqual(null, levels.top(0));
    try testing.expectEqual(&cores[0], levels.topAbove(-1000));
}
