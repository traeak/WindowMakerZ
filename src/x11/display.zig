//! The connection to the X server, and what it tells about itself.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;
const tr = common.tr;

/// Everybody in x11/ uses it as c.dpy. Null while there is no connection.
export var dpy: ?*c.Display = null;

export fn wDisplayName(name: ?[*:0]const u8) [*:0]const u8 {
    return c.XDisplayName(name);
}

export fn wOpenDisplayName() [*:0]const u8 {
    return c.XDisplayString(dpy);
}

export fn wOpenDisplay(name: ?[*:0]const u8) c.Bool {
    dpy = c.XOpenDisplay(name) orelse return c.False;
    // The programs that we start should not have it
    if (std.c.fcntl(c.XConnectionNumber(dpy), std.posix.F.SETFD, @as(c_int, std.posix.FD_CLOEXEC)) < 0) {
        common.err(@src(), "error setting close-on-exec flag for X connection", .{});
        std.process.exit(1);
    }
    return c.True;
}

export fn wCloseDisplay() void {
    const display = dpy orelse return;
    _ = c.XCloseDisplay(display);
    dpy = null;
}

/// Has to come before the connection, but after setlocale().
export fn wUseLocaleForInput() void {
    if (c.XSupportsLocale() == 0) common.warning(@src(), tr("X server does not support locale"), .{});
    if (c.XSetLocaleModifiers("") == null) common.warning(@src(), tr("cannot set locale modifiers"), .{});
}

// Extensions

export fn wFindExtensions() void {
    const known = &c.w_global.xext;
    var first_error: c_int = undefined;
    if (@hasDecl(c, "USE_XSHAPE")) known.shape.supported = c.XShapeQueryExtension(dpy, &known.shape.event_base, &first_error);
    if (@hasDecl(c, "USE_RANDR")) known.randr.supported = @intFromBool(findRandR(&known.randr.event_base));
    known.xkb.supported = c.XkbQueryExtension(dpy, null, &known.xkb.event_base, null, null, null);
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

export fn wScreenCount() c_int {
    return c.XScreenCount(dpy);
}

pub export fn wDefaultScreen() c_int {
    return c.XDefaultScreen(dpy);
}

export fn wGetScreenSize(number: c_int, width: *c_int, height: *c_int, depth: ?*c_int) void {
    width.* = c.XDisplayWidth(dpy, number);
    height.* = c.XDisplayHeight(dpy, number);
    if (depth) |p| p.* = c.XDefaultDepth(dpy, number);
}

export fn wGetRootWindow(number: c_int) c.Window {
    return c.XRootWindow(dpy, number);
}

export fn wCreateToolkitScreen(screen: *const c.WScreen) ?*c.WMScreen {
    return c.WMCreateScreenWithRContext(dpy, screen.screen, screen.rcontext);
}

// Fonts

pub fn dotsPerInch() f64 {
    const screen = wDefaultScreen();
    const height: f64 = @floatFromInt(c.XDisplayHeight(dpy, screen));
    const mm: f64 = @floatFromInt(@max(1, c.XDisplayHeightMM(dpy, screen)));
    return height * 25.4 / mm;
}

/// The order of the colors in a pixel of the monitor. The numbers of XRender are
/// those of fontconfig.
pub fn subpixelOrder() c_int {
    return c.XRenderQuerySubpixelOrder(dpy, wDefaultScreen());
}

/// What the user has set for all programs with xrdb, if anything.
pub fn resource(program: [*:0]const u8, name: [*:0]const u8) ?[:0]const u8 {
    return std.mem.span(@as([*:0]const u8, c.XGetDefault(dpy, program, name) orelse return null));
}
