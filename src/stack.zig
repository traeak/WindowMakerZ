//! The order of the windows in one level, as a list: every window knows its neighbours.
//! Changes only the list; see stacking.zig for the rest.

const std = @import("std");
const x11_window_zig = @import("x11/window.zig");
const Core = x11_window_zig.Core;

pub fn above(core: *const Core) ?*Core {
    return core.stacking.*.above;
}

pub fn under(core: *const Core) ?*Core {
    return core.stacking.*.under;
}

/// The window that this one belongs to, if it is a transient.
pub fn owner(core: *const Core) ?*Core {
    return core.stacking.*.child_of;
}

pub fn lowest(top: *Core) *Core {
    var core = top;
    while (under(core)) |next| core = next;
    return core;
}

/// Its neighbours forget it.
pub fn unlink(core: *const Core) void {
    if (under(core)) |next| next.stacking.*.above = above(core);
    if (above(core)) |previous| previous.stacking.*.under = under(core);
}

/// Directly under the other one.
pub fn insertUnder(core: *Core, other: *Core) void {
    core.stacking.*.above = other;
    core.stacking.*.under = under(other);
    if (under(other)) |next| next.stacking.*.above = core;
    other.stacking.*.under = core;
}

/// As the new top of the list with this old one.
pub fn insertOver(core: *Core, top: ?*Core) void {
    core.stacking.*.above = null;
    core.stacking.*.under = top;
    if (top) |other| other.stacking.*.above = core;
}

/// The lowest transient of the window, from `first` on.
pub fn lowestTransient(first: ?*Core, of: *const Core) ?*Core {
    var found: ?*Core = null;
    var next = first;
    while (next) |core| : (next = under(core)) {
        if (owner(core) == of) found = core;
    }
    return found;
}

/// The transients of the window forget it.
pub fn disown(top: *Core, of: *const Core) void {
    var next: ?*Core = top;
    while (next) |core| : (next = under(core)) {
        if (owner(core) == of) core.stacking.*.child_of = null;
    }
}

/// Under which one a window goes when it is lowered. Transients stay above their owner.
/// One that is under it (its program can do that) stays there, or gets closer to it.
pub fn placeToLower(top: *Core, its_owner: ?*const Core) *Core {
    if (top == its_owner) return top;
    var core = top;
    while (under(core)) |next| {
        if (next == its_owner) break;
        core = next;
    }
    return core;
}

const TestList = struct {
    stackings: [4]x11_window_zig.Stacking = undefined,
    cores: [4]Core = undefined,

    /// The first one is the top.
    fn init(list: *TestList) void {
        for (&list.cores, &list.stackings) |*core, *stacking| {
            stacking.* = std.mem.zeroes(x11_window_zig.Stacking);
            core.* = std.mem.zeroes(Core);
            core.stacking = stacking;
        }
        for (list.cores[1..], list.cores[0..3]) |*core, *previous| insertUnder(core, previous);
    }

    fn expect(list: *TestList, order: []const usize) !void {
        var previous: ?*Core = null;
        var next: ?*Core = &list.cores[order[0]];
        for (order) |i| {
            try std.testing.expectEqual(@as(?*Core, &list.cores[i]), next);
            try std.testing.expectEqual(previous, above(next.?));
            previous = next;
            next = under(next.?);
        }
        try std.testing.expectEqual(null, next);
    }
};

test "move in the list" {
    var list: TestList = .{};
    list.init();
    const cores = &list.cores;
    try list.expect(&.{ 0, 1, 2, 3 });
    try std.testing.expectEqual(&cores[3], lowest(&cores[1]));
    unlink(&cores[2]);
    try list.expect(&.{ 0, 1, 3 });
    insertOver(&cores[2], &cores[0]);
    try list.expect(&.{ 2, 0, 1, 3 });
    unlink(&cores[0]);
    insertUnder(&cores[0], &cores[3]);
    try list.expect(&.{ 2, 1, 3, 0 });
}

test "transients" {
    var list: TestList = .{};
    list.init();
    const cores = &list.cores;
    try std.testing.expectEqual(null, lowestTransient(&cores[0], &cores[3]));
    list.stackings[0].child_of = &cores[3];
    list.stackings[2].child_of = &cores[3];
    try std.testing.expectEqual(@as(?*Core, &cores[2]), lowestTransient(&cores[0], &cores[3]));
    try std.testing.expectEqual(null, lowestTransient(under(&cores[2]), &cores[3]));
    try std.testing.expectEqual(&cores[3], placeToLower(&cores[0], null));
    try std.testing.expectEqual(&cores[1], placeToLower(&cores[0], &cores[2]));
    list.stackings[1].child_of = &cores[2];
    disown(&cores[0], &cores[3]);
    try std.testing.expectEqual(null, owner(&cores[0]));
    try std.testing.expectEqual(@as(?*Core, &cores[2]), owner(&cores[1]));
    try std.testing.expectEqual(null, owner(&cores[2]));
}
