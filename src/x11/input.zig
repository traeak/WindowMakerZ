//! Taking the pointer, the keyboard or the whole server for ourselves, and asking
//! where the pointer is.

const common = @import("../common.zig");
const c = common.c;
const cursors = @import("cursors.zig");

/// Until wUngrabPointer(). With `by_window`, windows of ours get their events as
/// usual. A cursor that is None in the configuration keeps the
/// one that is shown.
export fn wGrabPointer(window: c.Window, by_window: c.Bool, events: c_uint, cursor: c.w_cursor) c.Bool {
    const result = c.XGrabPointer(c.dpy, window, by_window, events, c.GrabModeAsync, c.GrabModeAsync, c.None, cursors.wCursorOf(cursor), c.CurrentTime);
    return @intFromBool(result == c.GrabSuccess);
}

/// While something is dragged with a pointer that we have already.
export fn wChangeGrabCursor(cursor: c.w_cursor) void {
    _ = c.XChangeActivePointerGrab(c.dpy, c.DRAG_EVENTS, cursors.wCursorOf(cursor), c.CurrentTime);
}

export fn wUngrabPointer() void {
    _ = c.XUngrabPointer(c.dpy, c.CurrentTime);
}

export fn wGrabKeyboard(window: c.Window, by_window: c.Bool) void {
    _ = c.XGrabKeyboard(c.dpy, window, by_window, c.GrabModeAsync, c.GrabModeAsync, c.CurrentTime);
}

export fn wUngrabKeyboard() void {
    _ = c.XUngrabKeyboard(c.dpy, c.CurrentTime);
}

/// The keyboard belongs to the program from now on.
export fn wFocusClient(window: *const c.WWindow) void {
    focus(window.client_win);
}

/// Has the focus when no program can have it.
export fn wInitFocus(screen: *c.WScreen) void {
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.event_mask = c.KeyPressMask | c.KeyReleaseMask;
    attributes.override_redirect = c.True;
    screen.no_focus_win = c.XCreateWindow(
        c.dpy,
        screen.root_win,
        -10,
        -10,
        4,
        4,
        0,
        0,
        c.InputOnly,
        null,
        c.CWEventMask | c.CWOverrideRedirect,
        &attributes,
    );
    _ = c.XMapWindow(c.dpy, screen.no_focus_win);
    wFocusNothing(screen);
}

export fn wFocusNothing(screen: *const c.WScreen) void {
    focus(screen.no_focus_win);
}

/// Whatever is under the pointer.
export fn wFocusPointer() void {
    focus(c.PointerRoot);
}

fn focus(window: c.Window) void {
    _ = c.XSetInputFocus(c.dpy, window, c.RevertToParent, c.CurrentTime);
}

/// No other program can do anything until wUngrabServer().
export fn wGrabServer() void {
    _ = c.XGrabServer(c.dpy);
}

export fn wUngrabServer() void {
    c.wForgetProperties();
    _ = c.XUngrabServer(c.dpy);
}

/// The child of the root window under the pointer, or None, the position on the
/// screen, and the buttons and modifiers. Each may be NULL. Returns False if the
/// pointer is on another screen.
export fn wQueryPointer(screen: *const c.WScreen, child: ?*c.Window, x: ?*c_int, y: ?*c_int, state: ?*c_uint) c.Bool {
    var root: c.Window = undefined;
    var window: c.Window = undefined;
    var root_x: c_int = undefined;
    var root_y: c_int = undefined;
    var window_x: c_int = undefined;
    var window_y: c_int = undefined;
    var mask: c_uint = undefined;
    const here = c.XQueryPointer(c.dpy, screen.root_win, &root, &window, &root_x, &root_y, &window_x, &window_y, &mask);
    if (child) |p| p.* = window;
    if (x) |p| p.* = root_x;
    if (y) |p| p.* = root_y;
    if (state) |p| p.* = mask;
    return here;
}

export fn wWarpPointer(screen: *const c.WScreen, x: c_int, y: c_int) void {
    _ = c.XWarpPointer(c.dpy, c.None, screen.root_win, 0, 0, 0, 0, x, y);
}

/// Relative to where it is.
export fn wWarpPointerBy(x: c_int, y: c_int) void {
    _ = c.XWarpPointer(c.dpy, c.None, c.None, 0, 0, 0, 0, x, y);
}
