//! Which window is above which. Windows are only above others of the same level or of a
//! lower one. The levels of the screen have the top window of each.

const std = @import("std");
const common = @import("common.zig");
const Levels = @import("levels.zig").Levels;
const notifications = @import("notifications.zig");
const objects = @import("x11/objects.zig");
const screens = @import("screen.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const stack = @import("stack.zig");
const window_zig = @import("window.zig");
const x11_client = @import("x11/client.zig");
const x11_window_zig = @import("x11/window.zig");
const Core = x11_window_zig.Core;

fn levelOf(core: *const Core) c_int {
    return core.stacking.?.window_level;
}

fn topOf(screen: *const screens.Screen, level: c_int) ?*Core {
    return Levels.of(screen).top(level);
}

fn setTop(screen: *const screens.Screen, level: c_int, core: ?*Core) void {
    Levels.of(screen).setTop(gpa, level, core) catch common.oom();
}

fn putOnTop(core: *Core) void {
    const screen: *const screens.Screen = core.screen_ptr;
    stack.insertOver(core, topOf(screen, levelOf(core)));
    setTop(screen, levelOf(core), core);
}

fn takeOut(core: *Core) void {
    if (stack.above(core) == null) setTop(core.screen_ptr, levelOf(core), stack.under(core));
    stack.unlink(core);
}

fn tellOrderChanged(screen: *screens.Screen) void {
    notifications.reset_stacking.tell(screen);
}

fn tellMoved(core: *const Core) void {
    const window: *window_zig.Window = window_zig.wWindowFor(core.window) orelse return;
    notifications.changed_stacking.tell(window);
}

/// Asks the server for the order, and corrects it where the levels are mixed up.
pub fn RemakeStackList(screen: *screens.Screen) void {
    var count: c_uint = undefined;
    const windows: [*]c.Window = x11_client.wChildrenOf(screen.root_win, &count) orelse {
        common.warning(@src(), common.tr("could not get window list!!"), .{});
        return;
    };
    defer common.free(windows);
    Levels.of(screen).entries.clearRetainingCapacity();
    screen.window_count = 0;
    for (windows[0..count]) |window| {
        const core: *Core = objects.wStackedOf(window) orelse continue;
        putOnTop(core);
        screen.window_count += 1;
    }
    CommitStacking(screen);
}

/// Gives the server the order of all windows.
pub fn CommitStacking(screen: *screens.Screen) void {
    var cores: std.ArrayList(*Core) = .empty;
    defer cores.deinit(gpa);
    var all = Levels.of(screen).fromTop();
    while (all.next()) |core| cores.append(gpa, core) catch common.oom();
    x11_window_zig.wCoreRestack(cores.items.ptr, cast(c_int, cores.items.len));
    tellOrderChanged(screen);
}

/// Gives the server the place of one window.
pub fn CommitStackingForWindow(core: *Core) void {
    if (stack.above(core)) |above| {
        x11_window_zig.wCorePlaceUnder(core, above);
    } else if (Levels.of(core.screen_ptr).topAbove(levelOf(core))) |top| {
        x11_window_zig.wCorePlaceUnder(core, stack.lowest(top));
    } else {
        x11_window_zig.wCoreRaise(core);
    }
}

/// To the top of its level, and its transients with it.
pub fn wRaiseFrame(core: *Core) void {
    if (stack.above(core) == null) return;
    takeOut(core);
    putOnTop(core);
    // From bottom to top, so that they keep their order
    while (stack.lowestTransient(stack.under(core), core)) |transient| wRaiseFrame(transient);
    CommitStackingForWindow(core);
    tellMoved(core);
}

/// To the bottom of its level, or directly above its owner.
pub fn wLowerFrame(core: *Core) void {
    const under = stack.under(core) orelse return;
    const owner = stack.owner(core);
    if (under == owner) return;
    takeOut(core);
    const top = topOf(core.screen_ptr, levelOf(core)).?;
    stack.insertUnder(core, stack.placeToLower(top, owner));
    CommitStackingForWindow(core);
    tellMoved(core);
}

/// Raises the window if another one covers it, and lowers it if not.
pub fn wRaiseLowerFrame(core: *Core) void {
    const window: *window_zig.Window = @ptrCast(@alignCast(core.descriptor.parent));
    var next = stack.above(core);
    while (next) |other| : (next = stack.above(other)) {
        if (other.descriptor.parent_type != .window) continue;
        const other_window: *window_zig.Window = @ptrCast(@alignCast(other.descriptor.parent));
        if (window_zig.wWindowObscuresWindow(other_window, window) != 0 and other_window.flags.mapped) return wRaiseFrame(core);
    }
    wLowerFrame(core);
}

/// To the top of its level, but under its transients.
pub fn AddToStackList(core: *Core) void {
    const screen: *screens.Screen = core.screen_ptr;
    screen.window_count += 1;
    objects.wStackedAdd(core);
    if (stack.lowestTransient(topOf(screen, levelOf(core)), core)) |transient| {
        stack.insertUnder(core, transient);
    } else {
        putOnTop(core);
    }
    CommitStacking(screen);
}

/// Directly under the other one, and to the same level.
pub fn MoveInStackListUnder(other: ?*Core, core: *Core) void {
    const above = other orelse return;
    if (stack.above(core) == above) return;
    ChangeStackingLevel(core, levelOf(above));
    takeOut(core);
    stack.insertUnder(core, above);
    x11_window_zig.wCorePlaceUnder(core, above);
    tellOrderChanged(core.screen_ptr);
}

/// For a window that is about to go away. Its transients do not have an owner anymore.
pub fn RemoveFromStackList(core: *Core) void {
    if (!remove(core)) return;
    tellOrderChanged(core.screen_ptr);
    for (Levels.of(core.screen_ptr).entries.items) |level| stack.disown(level.top, core);
}

/// Does not tell anybody, because it may come back. Returns whether it was there.
fn remove(core: *Core) bool {
    if (objects.wStackedRemove(core) == 0) {
        common.warning(@src(), "the window is not in the stacking list", .{});
        return false;
    }
    const screen: *screens.Screen = core.screen_ptr;
    takeOut(core);
    screen.window_count -= 1;
    return true;
}

/// To the bottom of a higher level, or to the top of a lower one.
pub fn ChangeStackingLevel(core: *Core, level: c_int) void {
    const old_level = levelOf(core);
    if (old_level == level) return;
    _ = remove(core);
    // Programs can ask for any number
    core.stacking.?.window_level = @truncate(level);
    AddToStackList(core);
    if (old_level > level) wRaiseFrame(core) else wLowerFrame(core);
}
