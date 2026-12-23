//! What the windows of the X server stand for. Events only name a window.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;

fn Table(comptime T: type) type {
    return std.AutoHashMapUnmanaged(c.Window, *T);
}

/// Windows of ours, and those of the clients that we manage.
var objects: Table(c.WObjDescriptor) = .empty;
/// By the window that leads the group.
var applications: Table(c.WApplication) = .empty;
/// Those that have a place in the stacking order.
var stacked: Table(c.WCoreWindow) = .empty;

export fn wObjectOf(window: c.Window) ?*c.WObjDescriptor {
    return objects.get(window);
}

/// Replaces what the window stood for before.
export fn wObjectAdd(window: c.Window, object: *c.WObjDescriptor) void {
    objects.put(common.gpa, window, object) catch common.oom();
}

export fn wObjectRemove(window: c.Window) void {
    _ = objects.remove(window);
}

export fn wApplicationOf(window: c.Window) ?*c.WApplication {
    return applications.get(window);
}

export fn wApplicationAdd(window: c.Window, application: *c.WApplication) void {
    applications.put(common.gpa, window, application) catch common.oom();
}

export fn wApplicationRemove(window: c.Window) void {
    _ = applications.remove(window);
}

export fn wStackedOf(window: c.Window) ?*c.WCoreWindow {
    return stacked.get(window);
}

export fn wStackedAdd(core: *c.WCoreWindow) void {
    stacked.put(common.gpa, core.window, core) catch common.oom();
}

/// Returns whether it was there.
export fn wStackedRemove(core: *const c.WCoreWindow) c.Bool {
    return @intFromBool(stacked.remove(core.window));
}
