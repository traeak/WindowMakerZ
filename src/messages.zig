//! What programs ask for with messages. Those of EWMH are in requests.zig.

const std = @import("std");
const common = @import("common.zig");
const defaults = @import("defaults.zig");
const requests = @import("requests.zig");
const colormap = @import("x11/colormap.zig");
const dragdrop = @import("x11/dragdrop.zig");
const events = @import("x11/events.zig");
const framewin = @import("framewin.zig");
const global = @import("global.zig");
const hide_zig = @import("hide.zig");
const miniaturize = @import("miniaturize.zig");
const objects = @import("x11/objects.zig");
const stacking = @import("stacking.zig");
const startup = @import("startup.zig");
const windows = @import("window.zig");
const c = common.c;
const tr = common.tr;

pub fn received(event: *c.WEvent) void {
    const atoms = &global.atom;
    const kind = event.message_type;
    const first = event.data.l[0];
    const maybe: ?*c.WWindow = windows.wWindowFor(event.window);

    if (kind == atoms.wm.change_state and event.format == 32 and first == c.IconicState) {
        const window = maybe orelse return;
        if (!window.flags.miniaturized) miniaturize.wIconifyWindow(window);
    } else if (kind == atoms.wm.colormap_notify and event.format == 32) {
        const screen = startup.wScreenForRootWindow(event.window) orelse return;
        colormap.wColormapAllowClientInstallation(screen, @intFromBool(event.data.l[1] == 1));
    } else if (kind == atoms.wmaker.command) {
        obey(&event.data.b);
    } else if (kind == atoms.wmaker.wm_function) {
        hide(event.window, maybe, first);
    } else if (kind == atoms.gnustep.wm_attr) {
        const window = maybe orelse return;
        if (first != c.GSWindowLevelAttr) return;
        const level: c_int = @truncate(event.data.l[1]);
        const core = window.frame.*.core;
        if (core.*.stacking.*.window_level != level) stacking.ChangeStackingLevel(core, level);
    } else if (kind == atoms.gnustep.titlebar_state) {
        const window = maybe orelse return;
        framewin.wFrameWindowChangeState(window.frame, switch (first) {
            c.WMTitleBarNormal => c.WS_UNFOCUSED,
            c.WMTitleBarMain => c.WS_PFOCUSED,
            c.WMTitleBarKey => c.WS_FOCUSED,
            else => return,
        });
    } else if (kind == atoms.wm.ignore_focus_events) {
        const screen: *c.WScreen = startup.wScreenForRootWindow(event.window) orelse return;
        screen.flags.ignore_focus_events = first != 0;
    } else if (!requests.received(event)) {
        if (@hasDecl(c, "USE_DOCK_XDND")) if (dragdrop.wHandleDragMessage(event) != 0) return;
        passOn(event);
    }
}

fn obey(data: *const [20]u8) void {
    var command: [21:0]u8 = @splat(0);
    command[0..data.len].* = data.*;
    if (std.mem.eql(u8, std.mem.sliceTo(&command, 0), "Reconfigure")) {
        common.warning(@src(), tr("Got Reconfigure command"), .{});
        defaults.checkFiles();
    } else common.warning(@src(), tr("Got unknown command %s"), .{&command});
}

/// The message can be about a program or about one of its windows.
fn hide(window: c.Window, maybe: ?*c.WWindow, function: c_long) void {
    const application: ?*c.WApplication = objects.wApplicationOf(window);
    switch (function) {
        c.WMFHideOtherApplications => if (application) |known| {
            hide_zig.wHideOtherApplications(known.main_window_desc);
        } else if (maybe) |managed| hide_zig.wHideOtherApplications(managed),
        c.WMFHideApplication => if (application) |known| {
            hide_zig.wHideApplication(known);
        } else if (maybe) |managed| hide_zig.wHideApplication(objects.wApplicationOf(managed.main_window)),
        else => {},
    }
}

/// Not in any standard, but drag and drop of OffiX needs it: the frame of an icon got the
/// message, but it was meant for the window in the icon.
fn passOn(event: *const c.WEvent) void {
    const object: *c.WObjDescriptor = objects.wObjectOf(event.window) orelse return;
    const icon: *c.WIcon = switch (object.parent_type) {
        c.WCLASS_MINIWINDOW => @ptrCast(@alignCast(object.parent orelse return)),
        c.WCLASS_DOCK_ICON, c.WCLASS_APPICON => @as(*c.WAppIcon, @ptrCast(@alignCast(object.parent))).icon orelse return,
        else => return,
    };
    const owner: *c.WWindow = icon.owner orelse return;
    if (owner.client_win != event.window) events.wPassMessageOn(event, owner.client_win);
}
