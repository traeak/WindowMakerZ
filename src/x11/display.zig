//! The connection to the X server, and what it tells about itself.

const std = @import("std");
const common = @import("../common.zig");
const global = @import("../global.zig");
const c = common.c;
const tr = common.tr;

/// Everybody in x11/ uses it as dpy. Null while there is no connection.
pub var dpy: ?*c.Display = null;

/// Without a name it is the one of the environment.
pub fn wDisplayName(name: ?[*:0]const u8) [*:0]const u8 {
    return c.XDisplayName(name);
}

/// Of the connection that is open.
pub fn wOpenDisplayName() [*:0]const u8 {
    return c.XDisplayString(dpy);
}

pub fn wOpenDisplay(name: ?[*:0]const u8) bool {
    dpy = c.XOpenDisplay(name) orelse return false;
    // The programs that we start should not have it
    if (std.c.fcntl(c.XConnectionNumber(dpy), std.posix.F.SETFD, @as(c_int, std.posix.FD_CLOEXEC)) < 0) {
        common.err(@src(), "error setting close-on-exec flag for X connection", .{});
        std.process.exit(1);
    }
    return true;
}

/// Also if it is not open.
pub fn wCloseDisplay() void {
    const display = dpy orelse return;
    _ = c.XCloseDisplay(display);
    dpy = null;
}

/// Has to come before the connection, but after setlocale().
pub fn wUseLocaleForInput() void {
    if (c.XSupportsLocale() == 0) common.warning(@src(), tr("X server does not support locale"), .{});
    if (c.XSetLocaleModifiers("") == null) common.warning(@src(), tr("cannot set locale modifiers"), .{});
}

// Extensions

pub fn wFindExtensions() void {
    const known = &global.xext;
    var first_error: c_int = undefined;
    if (@hasDecl(c, "USE_XSHAPE")) known.shape.supported = c.XShapeQueryExtension(dpy, &known.shape.event_base, &first_error) != 0;
    if (@hasDecl(c, "USE_RANDR")) known.randr.supported = findRandR(&known.randr.event_base);
    var major: c_int = undefined;
    var minor: c_int = undefined;
    known.sync.supported = c.XSyncQueryExtension(dpy, &known.sync.event_base, &first_error) != 0 and c.XSyncInitialize(dpy, &major, &minor) != 0;
    known.xkb.supported = c.XkbQueryExtension(dpy, null, &known.xkb.event_base, null, null, null) != 0;
}

fn findRandR(event_base: *c_int) bool {
    var first_error: c_int = undefined;
    var major: c_int = 0;
    var minor: c_int = 0;
    if (c.XRRQueryExtension(dpy, event_base, &first_error) == 0) {
        common.warning(@src(), tr("RandR extension is not available"), .{});
    } else if (c.XRRQueryVersion(dpy, &major, &minor) == 0) {
        common.warning(@src(), tr("RandR version check failed, RandR disabled"), .{});
    } else if (major < 1 or (major == 1 and minor < 3)) {
        common.warning(@src(), tr("RandR version %d.%d found but RandR version >=1.3 required"), .{ major, minor });
    } else return true;
    return false;
}

// Screens

pub fn wScreenCount() c_int {
    return c.XScreenCount(dpy);
}

pub fn wDefaultScreen() c_int {
    return c.XDefaultScreen(dpy);
}

pub fn wGetScreenSize(number: c_int, width: *c_int, height: *c_int, depth: ?*c_int) void {
    width.* = c.XDisplayWidth(dpy, number);
    height.* = c.XDisplayHeight(dpy, number);
    if (depth) |p| p.* = c.XDefaultDepth(dpy, number);
}

pub fn wGetRootWindow(number: c_int) c.Window {
    return c.XRootWindow(dpy, number);
}
