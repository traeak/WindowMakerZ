//! Which window is above which. Windows are only above others of the same level or of a
//! lower one. The stacking list of the screen has the top window of each level.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const stack = @import("stack.zig");
const Core = c.WCoreWindow;

fn levelOf(core: *const Core) c_int {
    return core.stacking.*.window_level;
}

fn topOf(screen: *const c.WScreen, level: c_int) ?*Core {
    return @ptrCast(@alignCast(c.WMGetFromBag(screen.stacking_list, level)));
}

fn setTop(screen: *const c.WScreen, level: c_int, core: ?*Core) void {
    c.WMSetInBag(screen.stacking_list, level, core);
}

fn putOnTop(core: *Core) void {
    const screen: *const c.WScreen = core.screen_ptr;
    stack.insertOver(core, topOf(screen, levelOf(core)));
    setTop(screen, levelOf(core), core);
}

fn takeOut(core: *Core) void {
    if (stack.above(core) == null) setTop(core.screen_ptr, levelOf(core), stack.under(core));
    stack.unlink(core);
}

/// The top window of the next level that has windows.
fn topOfHigherLevel(screen: *const c.WScreen, level: c_int) ?*Core {
    var found: ?*Core = null;
    var iterator: c.WMBagIterator = undefined;
    var item = c.WMBagLast(screen.stacking_list, &iterator);
    while (iterator != null) : (item = c.WMBagPrevious(screen.stacking_list, &iterator)) {
        const top: *Core = @ptrCast(@alignCast(item));
        if (levelOf(top) <= level) break;
        found = top;
    }
    return found;
}

fn tellOrderChanged(screen: *c.WScreen) void {
    c.WMPostNotificationName(c.WMNResetStacking, screen, null);
}

fn tellMoved(core: *const Core, how: [:0]const u8) void {
    c.WMPostNotificationName(c.WMNChangedStacking, c.wWindowFor(core.window), @constCast(how.ptr));
}

/// Asks the server for the order, and corrects it where the levels are mixed up.
export fn RemakeStackList(screen: *c.WScreen) void {
    var count: c_uint = undefined;
    const windows: [*]c.Window = c.wChildrenOf(screen.root_win, &count) orelse {
        common.warning(@src(), common.tr("could not get window list!!"), .{});
        return;
    };
    defer c.wfree(windows);
    c.WMEmptyBag(screen.stacking_list);
    screen.window_count = 0;
    for (windows[0..count]) |window| {
        const core: *Core = c.wStackedOf(window) orelse continue;
        putOnTop(core);
        screen.window_count += 1;
    }
    CommitStacking(screen);
}

/// Gives the server the order of all windows.
export fn CommitStacking(screen: *c.WScreen) void {
    var cores: std.ArrayList(*Core) = .empty;
    defer cores.deinit(gpa);
    var iterator: c.WMBagIterator = undefined;
    var item = c.WMBagLast(screen.stacking_list, &iterator);
    while (iterator != null) : (item = c.WMBagPrevious(screen.stacking_list, &iterator)) {
        var next: ?*Core = @ptrCast(@alignCast(item));
        while (next) |core| : (next = stack.under(core)) cores.append(gpa, core) catch common.oom();
    }
    c.wCoreRestack(cores.items.ptr, cast(c_int, cores.items.len));
    tellOrderChanged(screen);
}

/// Gives the server the place of one window.
export fn CommitStackingForWindow(core: *Core) void {
    if (stack.above(core)) |above| {
        c.wCorePlaceUnder(core, above);
    } else if (topOfHigherLevel(core.screen_ptr, levelOf(core))) |top| {
        c.wCorePlaceUnder(core, stack.lowest(top));
    } else {
        c.wCoreRaise(core);
    }
}

/// To the top of its level, and its transients with it.
export fn wRaiseFrame(core: *Core) void {
    if (stack.above(core) == null) return;
    takeOut(core);
    putOnTop(core);
    // From bottom to top, so that they keep their order
    while (stack.lowestTransient(stack.under(core), core)) |transient| wRaiseFrame(transient);
    CommitStackingForWindow(core);
    tellMoved(core, "raise");
}

/// To the bottom of its level, or directly above its owner.
export fn wLowerFrame(core: *Core) void {
    const under = stack.under(core) orelse return;
    const owner = stack.owner(core);
    if (under == owner) return;
    takeOut(core);
    const top = topOf(core.screen_ptr, levelOf(core)).?;
    stack.insertUnder(core, stack.placeToLower(top, owner));
    CommitStackingForWindow(core);
    tellMoved(core, "lower");
}

/// Raises the window if another one covers it, and lowers it if not.
export fn wRaiseLowerFrame(core: *Core) void {
    const window: *c.WWindow = @ptrCast(@alignCast(core.descriptor.parent));
    var next = stack.above(core);
    while (next) |other| : (next = stack.above(other)) {
        if (other.descriptor.parent_type != c.WCLASS_WINDOW) continue;
        const other_window: *c.WWindow = @ptrCast(@alignCast(other.descriptor.parent));
        if (c.wWindowObscuresWindow(other_window, window) != 0 and other_window.flags.mapped) return wRaiseFrame(core);
    }
    wLowerFrame(core);
}

/// To the top of its level, but under its transients.
export fn AddToStackList(core: *Core) void {
    const screen: *c.WScreen = core.screen_ptr;
    screen.window_count += 1;
    c.wStackedAdd(core);
    if (stack.lowestTransient(topOf(screen, levelOf(core)), core)) |transient| {
        stack.insertUnder(core, transient);
    } else {
        putOnTop(core);
    }
    CommitStacking(screen);
}

/// Directly under the other one, and to the same level.
export fn MoveInStackListUnder(other: ?*Core, core: *Core) void {
    const above = other orelse return;
    if (stack.above(core) == above) return;
    ChangeStackingLevel(core, levelOf(above));
    takeOut(core);
    stack.insertUnder(core, above);
    c.wCorePlaceUnder(core, above);
    tellOrderChanged(core.screen_ptr);
}

/// For a window that is about to go away. Its transients do not have an owner anymore.
export fn RemoveFromStackList(core: *Core) void {
    if (!remove(core)) return;
    tellOrderChanged(core.screen_ptr);
    var iterator: c.WMBagIterator = undefined;
    const screen: *const c.WScreen = core.screen_ptr;
    var item = c.WMBagLast(screen.stacking_list, &iterator);
    while (iterator != null) : (item = c.WMBagPrevious(screen.stacking_list, &iterator)) {
        stack.disown(@ptrCast(@alignCast(item)), core);
    }
}

/// Does not tell anybody, because it may come back. Returns whether it was there.
fn remove(core: *Core) bool {
    if (c.wStackedRemove(core) == 0) {
        common.warning(@src(), "the window is not in the stacking list", .{});
        return false;
    }
    const screen: *c.WScreen = core.screen_ptr;
    takeOut(core);
    screen.window_count -= 1;
    return true;
}

/// To the bottom of a higher level, or to the top of a lower one.
export fn ChangeStackingLevel(core: *Core, level: c_int) void {
    const old_level = levelOf(core);
    if (old_level == level) return;
    _ = remove(core);
    // Programs can ask for any number
    core.stacking.*.window_level = @truncate(level);
    AddToStackList(core);
    if (old_level > level) wRaiseFrame(core) else wLowerFrame(core);
}
