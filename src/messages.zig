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
const gnustep = @import("gnustep.zig");
const hide_zig = @import("hide.zig");
const miniaturize = @import("miniaturize.zig");
const objects = @import("x11/objects.zig");
const stacking = @import("stacking.zig");
const startup = @import("startup.zig");
const windows = @import("window.zig");
const applications = @import("application.zig");
const icons = @import("icon.zig");
const screens = @import("screen.zig");
const appicons = @import("appicon.zig");
const c = common.c;
const tr = common.tr;

pub fn received(event: *events.Event) void {
    const atoms = &global.atom;
    const kind = event.message_type;
    const first = event.data.l[0];
    const maybe: ?*windows.Window = windows.wWindowFor(event.window);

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
        if (first != gnustep.given.window_level) return;
        const level: c_int = @truncate(event.data.l[1]);
        const core = window.frame.*.core;
        if (core.*.stacking.*.window_level != level) stacking.ChangeStackingLevel(core, level);
    } else if (kind == atoms.gnustep.titlebar_state) {
        const window = maybe orelse return;
        framewin.wFrameWindowChangeState(window.frame, switch (first) {
            gnustep.titlebar.normal => framewin.look.unfocused,
            gnustep.titlebar.main => framewin.look.semi_focused,
            gnustep.titlebar.key => framewin.look.focused,
            else => return,
        });
    } else if (kind == atoms.wm.ignore_focus_events) {
        const screen: *screens.Screen = startup.wScreenForRootWindow(event.window) orelse return;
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
fn hide(window: c.Window, maybe: ?*windows.Window, function: c_long) void {
    const application: ?*applications.Application = objects.wApplicationOf(window);
    switch (function) {
        gnustep.request.hide_other_applications => if (application) |known| {
            hide_zig.wHideOtherApplications(known.main_window_desc);
        } else if (maybe) |managed| hide_zig.wHideOtherApplications(managed),
        gnustep.request.hide_application => if (application) |known| {
            hide_zig.wHideApplication(known);
        } else if (maybe) |managed| hide_zig.wHideApplication(objects.wApplicationOf(managed.main_window)),
        else => {},
    }
}

/// Not in any standard, but drag and drop of OffiX needs it: the frame of an icon got the
/// message, but it was meant for the window in the icon.
fn passOn(event: *const events.Event) void {
    const object: *objects.Object = objects.wObjectOf(event.window) orelse return;
    const icon: *icons.Icon = switch (object.parent_type) {
        .miniwindow => @ptrCast(@alignCast(object.parent orelse return)),
        .dock_icon, .app_icon => @as(*appicons.AppIcon, @ptrCast(@alignCast(object.parent))).icon orelse return,
        else => return,
    };
    const owner: *windows.Window = icon.owner orelse return;
    if (owner.client_win != event.window) events.wPassMessageOn(event, owner.client_win);
}
