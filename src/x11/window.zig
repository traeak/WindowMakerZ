//! The windows that belong to the window manager itself: frames and their parts,
//! icons and menus. The rest of the window manager should only know them as
//! Core, and not talk to the X server about them.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;
const colors = @import("colors.zig");
const cursors = @import("cursors.zig");
const display = @import("display.zig");
const objects = @import("objects.zig");
const preferences = @import("../preferences.zig");
const screens = @import("../screen.zig");
const x11_client = @import("client.zig");
const gpa = common.gpa;

/// The place of a window among the others, see stack.zig.
pub const Stacking = struct {
    above: ?*Core = null,
    under: ?*Core = null,
    window_level: c_short,
    /// The owner of a transient window.
    child_of: ?*Core = null,
};

/// A window of ours.
pub const Core = struct {
    window: c.Window,
    width: c_int,
    height: c_int,
    screen_ptr: *screens.Screen,
    /// Only for x11/. Frames are like the window of the client.
    visual: [*c]c.Visual,
    depth: c_int,
    colormap: c.Colormap,
    descriptor: objects.Object = std.mem.zeroes(objects.Object),
    /// Not all windows have one.
    stacking: ?*Stacking = null,
};

/// What a window of ours wants to be told.
const pointer_events = c.ButtonPressMask | c.ButtonReleaseMask | c.ButtonMotionMask |
    c.ExposureMask | c.EnterWindowMask | c.LeaveWindowMask;

/// A child of the root window. It is not visible yet.
pub fn wCoreCreateTopLevel(
    screen: *screens.Screen,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    border_width: c_int,
    like: ?*const x11_client.Info,
) *Core {
    const look: colors.Look = if (like) |other|
        .{ .visual = other.visual, .depth = other.depth, .colormap = other.colormap }
    else
        .of(screen);
    var mask: c_ulong = c.CWBorderPixel | c.CWCursor | c.CWEventMask | c.CWOverrideRedirect | c.CWColormap;
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.override_redirect = c.True;
    attributes.cursor = cursors.wCursorOf(cursors.shapes.normal);
    attributes.border_pixel = 0;
    attributes.event_mask = c.SubstructureRedirectMask | pointer_events;
    attributes.colormap = look.colormap;
    if (preferences.use_saveunders != 0) {
        mask |= c.CWSaveUnder;
        attributes.save_under = c.True;
    }
    const window = c.XCreateWindow(
        display.dpy,
        screen.root_win,
        x,
        y,
        @bitCast(width),
        @bitCast(height),
        @bitCast(border_width),
        look.depth,
        c.CopyFromParent,
        @constCast(look.visual),
        mask,
        &attributes,
    );
    _ = c.XClearWindow(display.dpy, window);
    return create(screen, window, look, width, height);
}

/// A part of another window. It is not visible yet.
pub fn wCoreCreate(parent: *Core, x: c_int, y: c_int, width: c_int, height: c_int) *Core {
    const screen = parent.screen_ptr;
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.border_pixel = 0;
    attributes.cursor = cursors.wCursorOf(cursors.shapes.normal);
    attributes.event_mask = c.KeyPressMask | c.KeyReleaseMask | pointer_events;
    attributes.colormap = screen.w_colormap;
    const window = c.XCreateWindow(
        display.dpy,
        parent.window,
        x,
        y,
        @bitCast(width),
        @bitCast(height),
        0,
        screen.w_depth,
        c.CopyFromParent,
        screen.w_visual,
        c.CWBorderPixel | c.CWCursor | c.CWEventMask | c.CWColormap,
        &attributes,
    );
    return create(screen, window, .of(screen), width, height);
}

/// Shows where an icon will be, below the icon that is dragged. There are no events
/// for it.
pub fn wCoreCreateShadow(screen: *screens.Screen, size: c_int) *Core {
    const white: c.RColor = .{ .red = 255, .green = 255, .blue = 255, .alpha = 255 };
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.border_pixel = 0;
    attributes.save_under = c.True;
    attributes.override_redirect = c.True;
    attributes.background_pixel = colors.Look.of(screen).pixel(white);
    attributes.cursor = cursors.wCursorOf(cursors.shapes.normal);
    attributes.colormap = screen.w_colormap;
    const window = c.XCreateWindow(
        display.dpy,
        screen.root_win,
        0,
        0,
        @intCast(size),
        @intCast(size),
        0,
        screen.w_depth,
        c.CopyFromParent,
        screen.w_visual,
        c.CWBorderPixel | c.CWBackPixel | c.CWCursor | c.CWSaveUnder | c.CWOverrideRedirect | c.CWColormap,
        &attributes,
    );
    return create(screen, window, .of(screen), size, size);
}

fn create(screen: *screens.Screen, window: c.Window, look: colors.Look, width: c_int, height: c_int) *Core {
    const core = gpa.create(Core) catch common.oom();
    core.* = .{
        .window = window,
        .width = width,
        .height = height,
        .screen_ptr = screen,
        .visual = @constCast(look.visual),
        .depth = look.depth,
        .colormap = look.colormap,
    };
    core.descriptor.self = core;
    objects.wObjectAdd(window, &core.descriptor);
    return core;
}

fn lookOf(core: *const Core) colors.Look {
    return .{ .visual = core.visual, .depth = core.depth, .colormap = core.colormap };
}

pub fn wCoreDestroy(core: *Core) void {
    if (core.stacking) |stacking| gpa.destroy(stacking);
    objects.wObjectRemove(core.window);
    _ = c.XDestroyWindow(display.dpy, core.window);
    gpa.destroy(core);
}

/// Without a width or a height it stays as it is.
pub fn wCoreConfigure(core: *Core, x: c_int, y: c_int, width: c_int, height: c_int) void {
    const w = if (width <= 0) core.width else width;
    const h = if (height <= 0) core.height else height;
    var changes: c.XWindowChanges = undefined;
    changes.x = x;
    changes.y = y;
    var mask: c_uint = c.CWX | c.CWY;
    if (w != core.width or h != core.height) {
        mask |= c.CWWidth | c.CWHeight;
        changes.width = w;
        changes.height = h;
        core.width = w;
        core.height = h;
    }
    _ = c.XConfigureWindow(display.dpy, core.window, mask, &changes);
}

pub fn wCoreMap(core: *const Core) void {
    _ = c.XMapWindow(display.dpy, core.window);
}

pub fn wCoreMapRaised(core: *const Core) void {
    _ = c.XMapRaised(display.dpy, core.window);
}

pub fn wCoreMapChildren(core: *const Core) void {
    _ = c.XMapSubwindows(display.dpy, core.window);
}

pub fn wCoreUnmap(core: *const Core) void {
    _ = c.XUnmapWindow(display.dpy, core.window);
}

pub fn wCoreMove(core: *const Core, x: c_int, y: c_int) void {
    _ = c.XMoveWindow(display.dpy, core.window, x, y);
}

/// Only changes the window, not the size that we remember. The same goes for
/// wCoreMoveResize().
pub fn wCoreResize(core: *const Core, width: c_uint, height: c_uint) void {
    _ = c.XResizeWindow(display.dpy, core.window, width, height);
}

pub fn wCoreMoveResize(core: *const Core, x: c_int, y: c_int, width: c_uint, height: c_uint) void {
    _ = c.XMoveResizeWindow(display.dpy, core.window, x, y, width, height);
}

pub fn wCoreSetBorder(core: *const Core, color: c.RColor) void {
    _ = c.XSetWindowBorder(display.dpy, core.window, lookOf(core).pixel(color));
}

pub fn wCoreSetBorderWidth(core: *const Core, width: c_uint) void {
    _ = c.XSetWindowBorderWidth(display.dpy, core.window, width);
}

/// Above everything else. The list of stacking.zig does not notice; the same goes
/// for the next ones.
pub fn wCoreRaise(core: *const Core) void {
    _ = c.XRaiseWindow(display.dpy, core.window);
}

pub fn wCoreLower(core: *const Core) void {
    _ = c.XLowerWindow(display.dpy, core.window);
}

pub fn wCorePlaceUnder(core: *const Core, above: *const Core) void {
    var windows = [_]c.Window{ above.window, core.window };
    _ = c.XRestackWindows(display.dpy, &windows, windows.len);
}

/// Under a window that is not a Core.
pub fn wCorePlaceUnderWindow(core: *const Core, above: c.Window) void {
    var windows = [_]c.Window{ above, core.window };
    _ = c.XRestackWindows(display.dpy, &windows, windows.len);
}

/// Like a program asks for it. `mask` is CWStackMode, and CWSibling if there is one.
pub fn wCoreStack(core: *const Core, mask: c_uint, sibling: c.Window, mode: c_int) void {
    var changes: c.XWindowChanges = undefined;
    changes.sibling = sibling;
    changes.stack_mode = mode;
    _ = c.XConfigureWindow(display.dpy, core.window, mask, &changes);
}

/// Instead of an image.
pub fn wCoreSetBackground(core: *const Core, color: c.RColor) void {
    _ = c.XSetWindowBackground(display.dpy, core.window, lookOf(core).pixel(color));
}

/// Whether the server should keep what the window covers.
pub fn wCoreSaveUnder(core: *const Core, save: bool) void {
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.save_under = @intFromBool(save);
    _ = c.XChangeWindowAttributes(display.dpy, core.window, c.CWSaveUnder, &attributes);
}

/// Where a point of the screen is in the window.
pub fn wCoreFromScreen(core: *const Core, x: c_int, y: c_int, x_ret: *c_int, y_ret: *c_int) void {
    const screen = core.screen_ptr;
    var child: c.Window = undefined;
    _ = c.XTranslateCoordinates(display.dpy, screen.root_win, core.window, x, y, x_ret, y_ret, &child);
}

/// The first one is the uppermost.
pub fn wCoreRestack(cores: []const *const Core) void {
    const windows = gpa.alloc(c.Window, cores.len) catch common.oom();
    defer gpa.free(windows);
    for (windows, cores) |*window, core| window.* = core.window;
    _ = c.XRestackWindows(display.dpy, windows.ptr, common.cast(c_int, windows.len));
}
