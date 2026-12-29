//! The windows that belong to the window manager itself: frames and their parts,
//! icons and menus. The rest of the window manager should only know them as
//! WCoreWindow, and not talk to the X server about them.

const common = @import("../common.zig");
const c = common.c;
const colors = @import("colors.zig");
const cursors = @import("cursors.zig");
const objects = @import("objects.zig");
const gpa = common.gpa;
const Core = c.WCoreWindow;

/// What a window of ours wants to be told.
const pointer_events = c.ButtonPressMask | c.ButtonReleaseMask | c.ButtonMotionMask |
    c.ExposureMask | c.EnterWindowMask | c.LeaveWindowMask;

/// A child of the root window. It is not visible yet.
export fn wCoreCreateTopLevel(
    screen: *c.WScreen,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    border_width: c_int,
    like: ?*const c.WWindowInfo,
) *Core {
    const look: colors.Look = if (like) |other|
        .{ .visual = other.visual, .depth = other.depth, .colormap = other.colormap }
    else
        .of(screen);
    var mask: c_ulong = c.CWBorderPixel | c.CWCursor | c.CWEventMask | c.CWOverrideRedirect | c.CWColormap;
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.override_redirect = c.True;
    attributes.cursor = cursors.wCursorOf(c.WCUR_NORMAL);
    attributes.border_pixel = 0;
    attributes.event_mask = c.SubstructureRedirectMask | pointer_events;
    attributes.colormap = look.colormap;
    if (c.wPreferences.use_saveunders != 0) {
        mask |= c.CWSaveUnder;
        attributes.save_under = c.True;
    }
    const window = c.XCreateWindow(
        c.dpy,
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
    _ = c.XClearWindow(c.dpy, window);
    return create(screen, window, look, width, height);
}

/// A part of another window. It is not visible yet.
export fn wCoreCreate(parent: *Core, x: c_int, y: c_int, width: c_int, height: c_int) *Core {
    const screen: *c.WScreen = parent.screen_ptr;
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.border_pixel = 0;
    attributes.cursor = cursors.wCursorOf(c.WCUR_NORMAL);
    attributes.event_mask = c.KeyPressMask | c.KeyReleaseMask | pointer_events;
    attributes.colormap = screen.w_colormap;
    const window = c.XCreateWindow(
        c.dpy,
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
export fn wCoreCreateShadow(screen: *c.WScreen, size: c_int) *Core {
    const white: c.RColor = .{ .red = 255, .green = 255, .blue = 255, .alpha = 255 };
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.border_pixel = 0;
    attributes.save_under = c.True;
    attributes.override_redirect = c.True;
    attributes.background_pixel = colors.Look.of(screen).pixel(white);
    attributes.cursor = cursors.wCursorOf(c.WCUR_NORMAL);
    attributes.colormap = screen.w_colormap;
    const window = c.XCreateWindow(
        c.dpy,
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

fn create(screen: *c.WScreen, window: c.Window, look: colors.Look, width: c_int, height: c_int) *Core {
    const core: *Core = common.create(Core);
    core.window = window;
    core.width = width;
    core.height = height;
    core.screen_ptr = screen;
    core.visual = @constCast(look.visual);
    core.depth = look.depth;
    core.colormap = look.colormap;
    core.descriptor.self = core;
    objects.wObjectAdd(window, &core.descriptor);
    return core;
}

fn lookOf(core: *const Core) colors.Look {
    return .{ .visual = core.visual, .depth = core.depth, .colormap = core.colormap };
}

export fn wCoreDestroy(core: *Core) void {
    if (core.stacking != null) common.free(core.stacking);
    objects.wObjectRemove(core.window);
    _ = c.XDestroyWindow(c.dpy, core.window);
    common.free(core);
}

/// Without a width or a height it stays as it is.
export fn wCoreConfigure(core: *Core, x: c_int, y: c_int, width: c_int, height: c_int) void {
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
    _ = c.XConfigureWindow(c.dpy, core.window, mask, &changes);
}

export fn wCoreMap(core: *const Core) void {
    _ = c.XMapWindow(c.dpy, core.window);
}

export fn wCoreMapRaised(core: *const Core) void {
    _ = c.XMapRaised(c.dpy, core.window);
}

export fn wCoreMapChildren(core: *const Core) void {
    _ = c.XMapSubwindows(c.dpy, core.window);
}

export fn wCoreUnmap(core: *const Core) void {
    _ = c.XUnmapWindow(c.dpy, core.window);
}

export fn wCoreMove(core: *const Core, x: c_int, y: c_int) void {
    _ = c.XMoveWindow(c.dpy, core.window, x, y);
}

/// Only changes the window, not the size that we remember. The same goes for
/// wCoreMoveResize().
export fn wCoreResize(core: *const Core, width: c_uint, height: c_uint) void {
    _ = c.XResizeWindow(c.dpy, core.window, width, height);
}

export fn wCoreMoveResize(core: *const Core, x: c_int, y: c_int, width: c_uint, height: c_uint) void {
    _ = c.XMoveResizeWindow(c.dpy, core.window, x, y, width, height);
}

export fn wCoreSetBorder(core: *const Core, color: c.RColor) void {
    _ = c.XSetWindowBorder(c.dpy, core.window, lookOf(core).pixel(color));
}

export fn wCoreSetBorderWidth(core: *const Core, width: c_uint) void {
    _ = c.XSetWindowBorderWidth(c.dpy, core.window, width);
}

/// Above everything else. The list of stacking.c does not notice; the same goes
/// for the next ones.
export fn wCoreRaise(core: *const Core) void {
    _ = c.XRaiseWindow(c.dpy, core.window);
}

export fn wCoreLower(core: *const Core) void {
    _ = c.XLowerWindow(c.dpy, core.window);
}

export fn wCorePlaceUnder(core: *const Core, above: *const Core) void {
    var windows = [_]c.Window{ above.window, core.window };
    _ = c.XRestackWindows(c.dpy, &windows, windows.len);
}

/// Under a window that is not a WCoreWindow.
export fn wCorePlaceUnderWindow(core: *const Core, above: c.Window) void {
    var windows = [_]c.Window{ above, core.window };
    _ = c.XRestackWindows(c.dpy, &windows, windows.len);
}

/// Like a program asks for it. `mask` is CWStackMode, and CWSibling if there is one.
export fn wCoreStack(core: *const Core, mask: c_uint, sibling: c.Window, mode: c_int) void {
    var changes: c.XWindowChanges = undefined;
    changes.sibling = sibling;
    changes.stack_mode = mode;
    _ = c.XConfigureWindow(c.dpy, core.window, mask, &changes);
}

/// Instead of an image.
export fn wCoreSetBackground(core: *const Core, color: c.RColor) void {
    _ = c.XSetWindowBackground(c.dpy, core.window, lookOf(core).pixel(color));
}

/// Whether the server should keep what the window covers.
export fn wCoreSaveUnder(core: *const Core, save: c.Bool) void {
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.save_under = save;
    _ = c.XChangeWindowAttributes(c.dpy, core.window, c.CWSaveUnder, &attributes);
}

/// Where a point of the screen is in the window.
export fn wCoreFromScreen(core: *const Core, x: c_int, y: c_int, x_ret: *c_int, y_ret: *c_int) void {
    const screen: *const c.WScreen = core.screen_ptr;
    var child: c.Window = undefined;
    _ = c.XTranslateCoordinates(c.dpy, screen.root_win, core.window, x, y, x_ret, y_ret, &child);
}

/// The first one is the uppermost.
export fn wCoreRestack(cores: [*]const *const Core, count: c_int) void {
    const windows = gpa.alloc(c.Window, @intCast(count)) catch common.oom();
    defer gpa.free(windows);
    for (windows, cores) |*window, core| window.* = core.window;
    _ = c.XRestackWindows(c.dpy, windows.ptr, count);
}
