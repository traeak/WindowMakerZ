//! What the windows of the X server stand for. Events only name a window.

const std = @import("std");
const common = @import("../common.zig");
const appicons = @import("../appicon.zig");
const application_zig = @import("../application.zig");
const cores = @import("window.zig");
const events = @import("events.zig");
const framewin = @import("../framewin.zig");
const icons = @import("../icon.zig");
const menus = @import("../menu.zig");
const window_zig = @import("../window.zig");
const c = common.c;

/// What a window belongs to.
pub const Owner = union(enum) {
    unknown,
    /// The window of a client, or our frame around it.
    window: *window_zig.Window,
    menu: *menus.Menu,
    app_icon: *appicons.AppIcon,
    miniwindow: *icons.Icon,
    /// An app icon in a dock.
    dock_icon: *appicons.AppIcon,
    /// A part of a frame.
    frame: *framewin.Frame,

    /// In a dock or not.
    pub fn appIcon(owner: Owner) ?*appicons.AppIcon {
        return switch (owner) {
            .app_icon, .dock_icon => |icon| icon,
            else => null,
        };
    }
};

pub const Kind = std.meta.Tag(Owner);

pub const Handler = fn (object: *Object, event: *events.Event) void;

/// What a window of the X server stands for, and who gets its events.
pub const Object = struct {
    /// Null for the window of a client.
    core: ?*cores.Core = null,
    owner: Owner = .unknown,
    handle_expose: ?*const Handler = null,
    handle_mousedown: ?*const Handler = null,
    handle_enternotify: ?*const Handler = null,
    handle_leavenotify: ?*const Handler = null,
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
pub fn wStackedRemove(core: *const cores.Core) bool {
    return stacked.remove(core.window);
}
