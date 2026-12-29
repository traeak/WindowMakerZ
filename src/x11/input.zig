//! Taking the pointer, the keyboard or the whole server for ourselves, and asking
//! where the pointer is. Also which keys, clicks and other events we get at all.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;
const cursors = @import("cursors.zig");
const properties = @import("properties.zig");

/// What a loop wants to know while something is dragged.
pub const drag_events: c_uint = c.ButtonMotionMask | c.ButtonReleaseMask | c.ButtonPressMask;

/// Until wUngrabPointer(). With `by_window`, windows of ours get their events as
/// usual. A cursor that is None in the configuration keeps the
/// one that is shown.
export fn wGrabPointer(window: c.Window, by_window: c.Bool, events: c_uint, cursor: c.w_cursor) c.Bool {
    const result = c.XGrabPointer(c.dpy, window, by_window, events, c.GrabModeAsync, c.GrabModeAsync, c.None, cursors.wCursorOf(cursor), c.CurrentTime);
    return @intFromBool(result == c.GrabSuccess);
}

/// While something is dragged with a pointer that we have already.
export fn wChangeGrabCursor(cursor: c.w_cursor) void {
    _ = c.XChangeActivePointerGrab(c.dpy, drag_events, cursors.wCursorOf(cursor), c.CurrentTime);
}

/// For a loop of its own. The pointer cannot leave the window.
pub fn grabPointerInside(window: c.Window) void {
    _ = c.XGrabPointer(c.dpy, window, c.True, drag_events, c.GrabModeAsync, c.GrabModeAsync, window, c.None, c.CurrentTime);
}

export fn wUngrabPointer() void {
    _ = c.XUngrabPointer(c.dpy, c.CurrentTime);
}

/// How often the keyboard was grabbed. Shows whether it is still the same grab.
pub var wKeyboardGrabs: c_uint = 0;

export fn wGrabKeyboard(window: c.Window, by_window: c.Bool) void {
    wKeyboardGrabs +%= 1;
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

pub fn focus(window: c.Window) void {
    _ = c.XSetInputFocus(c.dpy, window, c.RevertToParent, c.CurrentTime);
}

/// No other program can do anything until wUngrabServer().
export fn wGrabServer() void {
    _ = c.XGrabServer(c.dpy);
}

export fn wUngrabServer() void {
    properties.wForgetProperties();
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

// Keys and buttons that we get although the window of a program is below

/// They change nothing about a key or a click.
var num_lock: c_uint = 0;
var scroll_lock: c_uint = 0;

/// Finds out which modifiers they are, and returns them.
export fn wFindLockModifiers() c_uint {
    const num_key = c.XKeysymToKeycode(c.dpy, c.XK_Num_Lock);
    const scroll_key = c.XKeysymToKeycode(c.dpy, c.XK_Scroll_Lock);
    const map: *c.XModifierKeymap = c.XGetModifierMapping(c.dpy) orelse return 0;
    defer _ = c.XFreeModifiermap(map);
    const each: usize = @intCast(map.max_keypermod);
    for (0..8 * each) |i| {
        const key = map.modifiermap[i];
        if (key == 0) continue;
        const mask = @as(c_uint, 1) << @intCast(i / each);
        if (key == num_key) num_lock = mask else if (key == scroll_key) scroll_lock = mask;
    }
    return num_lock | scroll_lock;
}

/// The modifiers together with each combination of the locks.
const WithLocks = struct {
    modifiers: c_uint,
    next_one: u4 = 0,

    fn next(all: *WithLocks) ?c_uint {
        while (all.next_one < 8) {
            const which = all.next_one;
            all.next_one += 1;
            if (which & 2 != 0 and num_lock == 0 or which & 4 != 0 and scroll_lock == 0) continue;
            var modifiers = all.modifiers;
            if (which & 1 != 0) modifiers |= c.LockMask;
            if (which & 2 != 0) modifiers |= num_lock;
            if (which & 4 != 0) modifiers |= scroll_lock;
            // These are all of them already
            if (all.modifiers == c.AnyModifier) all.next_one = 8;
            return modifiers;
        }
        return null;
    }
};

/// The window gets this key also if one of its children has the keyboard.
export fn wGrabKey(window: c.Window, key: c_int, modifiers: c_uint) void {
    var all: WithLocks = .{ .modifiers = modifiers };
    while (all.next()) |each| {
        _ = c.XGrabKey(c.dpy, key, each, window, c.True, c.GrabModeAsync, c.GrabModeAsync);
    }
}

export fn wUngrabKeys(window: c.Window) void {
    _ = c.XUngrabKey(c.dpy, c.AnyKey, c.AnyModifier, window);
}

/// We get this button before the window does. The pointer stands still then, until
/// wReleasePointer() or wPassClickOn().
export fn wGrabButton(window: c.Window, button: c_uint, modifiers: c_uint, events: c_uint, cursor: c.w_cursor) void {
    var all: WithLocks = .{ .modifiers = modifiers };
    while (all.next()) |each| {
        _ = c.XGrabButton(c.dpy, button, each, window, c.True, events, c.GrabModeSync, c.GrabModeAsync, c.None, cursors.wCursorOf(cursor));
    }
}

export fn wUngrabButtons(window: c.Window) void {
    _ = c.XUngrabButton(c.dpy, c.AnyButton, c.AnyModifier, window);
}

/// The click was for us.
export fn wReleasePointer() void {
    _ = c.XAllowEvents(c.dpy, c.AsyncPointer, c.CurrentTime);
}

/// The click was for the program.
export fn wPassClickOn() void {
    _ = c.XAllowEvents(c.dpy, c.ReplayPointer, c.CurrentTime);
}

/// The pointer stands still again with the next click.
export fn wReleasePointerForOneClick() void {
    _ = c.XAllowEvents(c.dpy, c.SyncPointer, c.CurrentTime);
}

export fn wReleaseKeyboard() void {
    _ = c.XAllowEvents(c.dpy, c.AsyncKeyboard, c.CurrentTime);
}

/// What we hear about: windows that want to appear or to change, and what happens
/// outside of all windows. Fails if there is another window manager.
export fn wListenToRoot(screen: *const c.WScreen) void {
    _ = c.XSelectInput(c.dpy, screen.root_win, c.LeaveWindowMask | c.EnterWindowMask | c.PropertyChangeMask |
        c.SubstructureNotifyMask | c.PointerMotionMask | c.SubstructureRedirectMask |
        c.ButtonPressMask | c.ButtonReleaseMask | c.KeyPressMask | c.KeyReleaseMask);

    if (c.w_global.xext.xkb.supported != 0) {
        const changes: c_uint = c.XkbNewKeyboardNotifyMask |
            if (@hasDecl(c, "KEEP_XKB_LOCK_STATUS")) c.XkbIndicatorStateNotifyMask | c.XkbStateNotifyMask else 0;
        _ = c.XkbSelectEvents(c.dpy, c.XkbUseCoreKbd, changes, changes);
    }
    if (@hasDecl(c, "USE_RANDR")) {
        if (c.w_global.xext.randr.supported != 0)
            c.XRRSelectInput(c.dpy, screen.root_win, c.RRScreenChangeNotifyMask | c.RRCrtcChangeNotifyMask | c.RROutputChangeNotifyMask);
    }
}

/// Types the key in the window, as if the user did. Some programs ignore this.
export fn wSendKey(window: c.Window, keycode: c.KeyCode, modifiers: c_uint) void {
    var event = std.mem.zeroes(c.XEvent);
    event.xkey = .{
        .type = c.KeyPress,
        .display = c.dpy,
        .window = window,
        .root = c.XDefaultRootWindow(c.dpy),
        .time = c.CurrentTime,
        .state = modifiers,
        .keycode = keycode,
        .same_screen = c.True,
    };
    _ = c.XSendEvent(c.dpy, window, c.False, c.KeyPressMask, &event);
    event.type = c.KeyRelease;
    _ = c.XSendEvent(c.dpy, window, c.True, c.KeyReleaseMask, &event);
}

/// Lets a window of ours believe that the button is no longer pressed.
export fn wSendButtonRelease(window: c.Window, button: c_uint, x_root: c_int, y_root: c_int) void {
    var event = std.mem.zeroes(c.XEvent);
    event.xbutton = .{
        .type = c.ButtonRelease,
        .window = window,
        .x_root = x_root,
        .y_root = y_root,
        .button = button,
    };
    _ = c.XSendEvent(c.dpy, window, c.False, c.ButtonReleaseMask, &event);
}
