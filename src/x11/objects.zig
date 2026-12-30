//! What the windows of the X server stand for. Events only name a window.

const std = @import("std");
const common = @import("../common.zig");
const application_zig = @import("../application.zig");
const cores = @import("window.zig");
const events = @import("events.zig");
const c = common.c;

/// What a window belongs to.
pub const Kind = enum(c_uint) {
    unknown,
    /// Of a client.
    window,
    menu,
    app_icon,
    /// Of the leader of a group.
    dummy_window,
    miniwindow,
    dock_icon,
    pager,
    text_input,
    frame,
};

/// What a window of the X server stands for, and who gets its events.
pub const Object = extern struct {
    /// What the handlers are for.
    self: ?*anyopaque,
    /// Event handlers.
    handle_expose: ?*const fn (sender: [*c]Object, event: [*c]events.Event) callconv(.c) void,
    handle_mousedown: ?*const fn (sender: [*c]Object, event: [*c]events.Event) callconv(.c) void,
    handle_enternotify: ?*const fn (sender: [*c]Object, event: [*c]events.Event) callconv(.c) void,
    handle_leavenotify: ?*const fn (sender: [*c]Object, event: [*c]events.Event) callconv(.c) void,
    /// What the window belongs to.
    parent_type: Kind,
    /// A window, a menu or an icon, as parent_type says.
    parent: ?*anyopaque,
};

fn Table(comptime T: type) type {
    return std.AutoHashMapUnmanaged(c.Window, *T);
}

/// Windows of ours, and those of the clients that we manage.
var objects: Table(Object) = .empty;
/// By the window that leads the group.
var applications: Table(application_zig.Application) = .empty;
/// Those that have a place in the stacking order.
var stacked: Table(cores.Core) = .empty;

pub fn wObjectOf(window: c.Window) ?*Object {
    return objects.get(window);
}

/// Replaces what the window stood for before.
pub fn wObjectAdd(window: c.Window, object: *Object) void {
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

pub fn wStackedOf(window: c.Window) ?*cores.Core {
    return stacked.get(window);
}

pub fn wStackedAdd(core: *cores.Core) void {
    stacked.put(common.gpa, core.window, core) catch common.oom();
}

/// Returns whether it was there.
pub fn wStackedRemove(core: *const cores.Core) c.Bool {
    return @intFromBool(stacked.remove(core.window));
}
