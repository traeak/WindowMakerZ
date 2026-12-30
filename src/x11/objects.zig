//! What the windows of the X server stand for. Events only name a window.

const std = @import("std");
const common = @import("../common.zig");
const application_zig = @import("../application.zig");
const c = common.c;

fn Table(comptime T: type) type {
    return std.AutoHashMapUnmanaged(c.Window, *T);
}

/// Windows of ours, and those of the clients that we manage.
var objects: Table(c.WObjDescriptor) = .empty;
/// By the window that leads the group.
var applications: Table(application_zig.Application) = .empty;
/// Those that have a place in the stacking order.
var stacked: Table(c.WCoreWindow) = .empty;

pub fn wObjectOf(window: c.Window) ?*c.WObjDescriptor {
    return objects.get(window);
}

/// Replaces what the window stood for before.
pub fn wObjectAdd(window: c.Window, object: *c.WObjDescriptor) void {
    objects.put(common.gpa, window, object) catch common.oom();
}

pub fn wObjectRemove(window: c.Window) void {
    _ = objects.remove(window);
}

pub fn wApplicationOf(window: c.Window) ?*application_zig.Application {
    return applications.get(window);
}

pub fn wApplicationAdd(window: c.Window, application: *application_zig.Application) void {
    applications.put(common.gpa, window, application) catch common.oom();
}

pub fn wApplicationRemove(window: c.Window) void {
    _ = applications.remove(window);
}

pub fn wStackedOf(window: c.Window) ?*c.WCoreWindow {
    return stacked.get(window);
}

pub fn wStackedAdd(core: *c.WCoreWindow) void {
    stacked.put(common.gpa, core.window, core) catch common.oom();
}

/// Returns whether it was there.
pub fn wStackedRemove(core: *const c.WCoreWindow) c.Bool {
    return @intFromBool(stacked.remove(core.window));
}
