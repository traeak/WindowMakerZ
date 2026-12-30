//! When there is a balloon, and what it says. balloonpaint.zig draws it.

const std = @import("std");
const common = @import("common.zig");
const timers = @import("timers.zig");
const balloonpaint = @import("balloonpaint.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const present = @import("x11/present.zig");
const x11_client = @import("x11/client.zig");
const applications = @import("application.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;

/// The rest of the program only knows that there is a struct _WBalloon.
const Balloon = struct {
    window: c.Window,
    /// Where the pointer was before.
    previous: c.WClassType = c.WCLASS_UNKNOWN,
    /// What the balloon belongs to.
    object: c.Window = c.None,
    height: c_int = 0,
    text: ?[*:0]u8 = null,
    preview: ?*c.RImage = null,
    timer: timers.Timer = 0,
    mapped: bool = false,
    /// There was one a moment ago, so the next one comes without delay.
    at_once: bool = false,

    fn of(screen: *c.WScreen) *Balloon {
        return @ptrCast(@alignCast(screen.balloon));
    }

    fn forget(balloon: *Balloon) void {
        if (balloon.text) |text| gpa.free(std.mem.span(text));
        balloon.text = null;
        if (balloon.preview) |preview| c.RReleaseImage(preview);
        balloon.preview = null;
    }
};

pub fn wBalloonInitialize(screen: *c.WScreen) void {
    const balloon = gpa.create(Balloon) catch common.oom();
    balloon.* = .{ .window = present.wCreatePopup(screen, 1, screen.icon_back_texture.*.normal) };
    screen.balloon = @ptrCast(balloon);
}

pub fn wBalloonHide(maybe: ?*c.WScreen) void {
    const balloon = Balloon.of(maybe orelse return);
    if (balloon.mapped) {
        present.wHidePopup(balloon.window);
        balloon.mapped = false;
    }
    timers.stop(&balloon.timer);
    balloon.previous = c.WCLASS_UNKNOWN;
}

pub fn wBalloonEnteredObject(screen: *c.WScreen, maybe: ?*c.WObjDescriptor) void {
    const balloon = Balloon.of(screen);
    if (balloon.timer != 0) {
        timers.stop(&balloon.timer);
        balloon.at_once = false;
    }
    balloon.forget();

    const object = maybe orelse {
        wBalloonHide(screen);
        balloon.at_once = false;
        return;
    };
    const wanted = switch (object.parent_type) {
        c.WCLASS_FRAME => preferences.window_balloon != 0,
        c.WCLASS_DOCK_ICON, c.WCLASS_APPICON => preferences.appicon_balloon != 0,
        c.WCLASS_MINIWINDOW => preferences.miniwin_title_balloon != 0 or preferences.miniwin_preview_balloon != 0,
        else => false,
    };
    if (wanted) switch (object.parent_type) {
        c.WCLASS_FRAME => enteredFrame(object),
        c.WCLASS_MINIWINDOW => enteredMiniwindow(object),
        else => enteredAppIcon(object),
    } else wBalloonHide(screen);
    balloon.previous = object.parent_type;
}

/// Only for titles that are too long for their title bar.
fn enteredFrame(object: *c.WObjDescriptor) void {
    const frame: *c.WFrameWindow = @ptrCast(@alignCast(object.parent));
    const screen: *c.WScreen = frame.core.*.screen_ptr;
    const titlebar: ?*c.WCoreWindow = frame.titlebar;

    if (@as(?*anyopaque, @ptrCast(titlebar)) != object.self or !frame.flags.is_client_window_frame) return wBalloonHide(screen);
    if (frame.title == null or !frame.flags.incomplete_title) return;
    const balloon = Balloon.of(screen);
    balloon.height = if (titlebar) |bar| cast(c_int, bar.height) else 0;
    balloon.text = common.copyText(frame.title);
    balloon.object = frame.core.*.window;
    showLater(screen);
}

fn enteredMiniwindow(object: *c.WObjDescriptor) void {
    const icon: *c.WIcon = @ptrCast(@alignCast(object.parent));
    const screen: *c.WScreen = icon.core.*.screen_ptr;

    if (icon.icon_name == null) return wBalloonHide(screen);
    const balloon = Balloon.of(screen);
    balloon.height = cast(c_int, icon.core.*.height);
    balloon.text = common.copyText(icon.icon_name);
    // The icon may go away before the timer ends
    if (icon.mini_preview != null) balloon.preview = c.RRetainImage(icon.mini_preview);
    balloon.object = icon.core.*.window;
    showSoon(screen, object.parent_type, c.WCLASS_APPICON);
}

fn enteredAppIcon(object: *c.WObjDescriptor) void {
    const app_icon: *c.WAppIcon = @ptrCast(@alignCast(object.parent));
    const core: *c.WCoreWindow = app_icon.icon.*.core;
    const screen: *c.WScreen = core.screen_ptr;
    const balloon = Balloon.of(screen);

    balloon.text = describe(screen, app_icon, object.parent_type == c.WCLASS_DOCK_ICON) orelse return wBalloonHide(screen);
    balloon.height = cast(c_int, core.height) - 2;
    balloon.object = core.window;
    showSoon(screen, object.parent_type, c.WCLASS_MINIWINDOW);
}

fn describe(screen: *c.WScreen, app_icon: *c.WAppIcon, docked: bool) ?[*:0]u8 {
    if (app_icon == @as(?*c.WAppIcon, screen.clip_icon)) {
        // There is not much space for the name of the workspace
        const name = screen.workspaces[@intCast(screen.current_workspace)].*.name;
        return if (std.mem.span(name).len > 5) common.copyText(name) else null;
    }
    const command: ?[*:0]const u8 = app_icon.command;
    const class: [*:0]const u8 = @as(?[*:0]const u8, app_icon.wm_class) orelse
        return if (command) |text| common.copyText(text) else null;
    // A docked program can lack one of the names
    const instance: [*:0]const u8 = @as(?[*:0]const u8, app_icon.wm_instance) orelse class;
    // All programs of GNUstep have the same class
    const name = if (std.mem.eql(u8, std.mem.span(class), "GNUstep")) instance else class;

    const line = command orelse return common.copyText(name);
    const windows = if (docked) countWindows(app_icon) else 0;
    const text = if (windows > 0)
        std.fmt.allocPrintSentinel(gpa, "{d} {s}\n({s})", .{ windows, name, line }, 0)
    else
        std.fmt.allocPrintSentinel(gpa, "{s}\n({s})", .{ instance, line }, 0);
    return (text catch common.oom()).ptr;
}

/// Only known for programs that we had to group ourselves.
fn countWindows(app_icon: *c.WAppIcon) c_uint {
    if (app_icon.main_window == c.None) return 0;
    const application: *applications.Application = objects.wApplicationOf(app_icon.main_window) orelse return 0;
    const leader: *c.WWindow = application.main_window_desc orelse return 0;
    const group: *c.WFakeGroupLeader = leader.fake_group orelse return 0;
    return @bitCast(group.retainCount - 1);
}

/// From one icon to the next there is no delay.
fn showSoon(screen: *c.WScreen, kind: c.WClassType, similar: c.WClassType) void {
    const balloon = Balloon.of(screen);
    if (!balloon.at_once or (balloon.previous != kind and balloon.previous != similar)) return showLater(screen);
    present.wHidePopup(balloon.window);
    show(screen);
}

fn showLater(screen: *c.WScreen) void {
    wBalloonHide(screen); // The one of the object before
    Balloon.of(screen).timer = timers.start(c.BALLOON_DELAY, screen, show);
}

fn show(screen: *c.WScreen) void {
    const balloon = Balloon.of(screen);
    balloon.timer = 0;
    balloon.at_once = true;

    var x: c_int = undefined;
    var y: c_int = undefined;
    var width: c_uint = undefined;
    var height: c_uint = undefined;
    if (x11_client.wGetPlace(balloon.object, &x, &y, &width, &height) == 0) {
        balloon.previous = c.WCLASS_UNKNOWN;
        return;
    }
    const with_preview = preferences.miniwin_preview_balloon != 0;
    if (if (with_preview) balloon.preview else null) |preview| {
        const title = if (preferences.miniwin_title_balloon != 0) balloon.text else null;
        balloonpaint.wBalloonShowPreview(screen, balloon.window, x, y, title, preview);
    } else {
        balloonpaint.wBalloonShowText(screen, balloon.window, x, y, cast(c_int, width), balloon.height, balloon.text);
    }
    balloon.mapped = true;
}
