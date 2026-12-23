//! The events that the server has sent, in the order in which they came. Whoever
//! waits here keeps the timers, the idle handlers and the signals going.
//!
//! Loops that follow the pointer take some kinds of events out of their order; the
//! others stay until somebody asks for them.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;
const dispatch = @import("dispatch.zig").dispatch;

extern fn W_WaitForInput(wait: c_int, fd: c_int) c_int;
extern fn W_CheckIdleHandlers() c_int;
extern fn W_CheckTimerHandlers() void;

/// What we have asked for goes to the server now, and not only when we wait for
/// something.
export fn wSendRequests() void {
    _ = c.XFlush(c.dpy);
}

/// Returns when the server has done everything that we have asked for. All the events
/// that come from it have arrived then.
export fn wWaitForServer() void {
    _ = c.XSync(c.dpy, c.False);
}

/// How many there are. Does not wait.
pub export fn wPendingEvents() c_int {
    return c.XPending(c.dpy);
}

/// The oldest one, or the next to come.
pub export fn wNextEvent(event: *c.WEvent) void {
    W_CheckTimerHandlers();
    while (c.XPending(c.dpy) == 0) {
        while (!arrives(null, false) and W_CheckIdleHandlers() != 0) W_CheckTimerHandlers();
        // Some may have arrived meanwhile
        _ = arrives(null, true);
        W_CheckTimerHandlers();
    }
    next(event);
}

/// The oldest one that the mask selects, or the next to come.
export fn wWaitForEvent(mask: c_long, event: *c.WEvent) void {
    W_CheckTimerHandlers();
    while (wTakeEventOf(mask, c.None, event) == 0) {
        while (!arrives(mask, false) and W_CheckIdleHandlers() != 0) W_CheckTimerHandlers();
        if (wTakeEventOf(mask, c.None, event) != 0) return;
        _ = arrives(mask, true);
        W_CheckTimerHandlers();
    }
}

/// Whether there is one. If it has to wait, it also returns when a timer is due,
/// or when something else than the server wants attention.
fn arrives(mask: ?c_long, wait: bool) bool {
    // Both send our requests if there is no event yet, so we do not need an answer
    if (mask) |wanted| {
        var event: c.XEvent = undefined;
        if (c.XCheckMaskEvent(c.dpy, wanted, &event) != 0) {
            _ = c.XPutBackEvent(c.dpy, &event);
            return true;
        }
    } else if (c.XPending(c.dpy) != 0) return true;
    return waitForInput(wait);
}

/// For the main loop, which looks after the rest itself.
pub fn next(event: *c.WEvent) void {
    _ = c.XNextEvent(c.dpy, &event.x11);
    describe(event);
}

pub fn waitForInput(wait: bool) bool {
    return W_WaitForInput(@intFromBool(wait), c.XConnectionNumber(c.dpy)) != 0;
}

/// The oldest one of this type for this window, or for any if it is None. Does
/// not wait. The event stays as it is if there is none.
pub export fn wTakeEvent(kind: c_int, window: c.Window, event: *c.WEvent) c.Bool {
    var found: c.XEvent = undefined;
    if (!take(kind, window, &found)) return c.False;
    event.x11 = found;
    describe(event);
    return c.True;
}

/// The same with a mask.
pub export fn wTakeEventOf(mask: c_long, window: c.Window, event: *c.WEvent) c.Bool {
    var found: c.XEvent = undefined;
    const taken = if (window == c.None) c.XCheckMaskEvent(c.dpy, mask, &found) else c.XCheckWindowEvent(c.dpy, window, mask, &found);
    if (taken == 0) return c.False;
    event.x11 = found;
    describe(event);
    return c.True;
}

/// Like wTakeEvent(), for those that only X has.
pub fn take(kind: c_int, window: c.Window, event: *c.XEvent) bool {
    if (window == c.None) return c.XCheckTypedEvent(c.dpy, kind, event) != 0;
    return c.XCheckTypedWindowEvent(c.dpy, window, kind, event) != 0;
}

/// Fills in what everybody can use.
pub fn describe(event: *c.WEvent) void {
    const source = &event.x11;
    const x11 = source.*;
    event.* = std.mem.zeroes(c.WEvent);
    source.* = x11;
    event.type = x11.type;
    event.send_event = x11.xany.send_event;
    event.window = x11.xany.window;
    switch (x11.type) {
        c.KeyPress, c.KeyRelease => {
            place(event, x11.xkey);
            event.keycode = x11.xkey.keycode;
        },
        c.ButtonPress, c.ButtonRelease => {
            place(event, x11.xbutton);
            event.button = x11.xbutton.button;
        },
        c.MotionNotify => place(event, x11.xmotion),
        c.EnterNotify, c.LeaveNotify => {
            place(event, x11.xcrossing);
            event.mode = x11.xcrossing.mode;
            event.detail = x11.xcrossing.detail;
        },
        c.FocusIn, c.FocusOut => {
            event.mode = x11.xfocus.mode;
            event.detail = x11.xfocus.detail;
        },
        c.Expose => {
            event.x = x11.xexpose.x;
            event.y = x11.xexpose.y;
            event.count = x11.xexpose.count;
        },
        c.ClientMessage => {
            event.message_type = x11.xclient.message_type;
            event.format = x11.xclient.format;
            event.data.l = x11.xclient.data.l;
        },
        c.PropertyNotify => event.time = x11.xproperty.time,
        c.SelectionClear => event.time = x11.xselectionclear.time,
        c.SelectionRequest => event.time = x11.xselectionrequest.time,
        c.SelectionNotify => event.time = x11.xselection.time,
        else => {},
    }
}

/// Of the pointer.
fn place(event: *c.WEvent, x11: anytype) void {
    event.root = x11.root;
    event.subwindow = x11.subwindow;
    event.time = x11.time;
    event.x = x11.x;
    event.y = x11.y;
    event.x_root = x11.x_root;
    event.y_root = x11.y_root;
    event.state = x11.state;
}

/// The same as wTakeEvent, but waits for so many milliseconds. Nothing else
/// happens meanwhile.
export fn wTakeEventWithin(milliseconds: c_int, kind: c_int, window: c.Window, event: *c.WEvent) c.Bool {
    const end = now() + milliseconds;
    while (wTakeEvent(kind, window, event) == 0) {
        const left = end - now();
        if (left <= 0) return c.False;
        var fds = [_]std.c.pollfd{.{ .fd = c.XConnectionNumber(c.dpy), .events = std.c.POLL.IN, .revents = 0 }};
        _ = std.c.poll(&fds, fds.len, @intCast(left));
    }
    return c.True;
}

fn now() i64 {
    var time: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &time);
    return time.sec * 1000 + @divTrunc(time.nsec, 1_000_000);
}

/// It is the next one then. The count of an expose event may be another one.
export fn wPutBackEvent(event: *const c.WEvent) void {
    var x11 = event.x11;
    if (x11.type == c.Expose) x11.xexpose.count = event.count;
    putBack(&x11);
}

pub fn putBack(event: *c.XEvent) void {
    _ = c.XPutBackEvent(c.dpy, event);
}

/// Lets everybody know whom it is for. May be called while another one is handled,
/// and may change it.
pub export fn wHandleEvent(event: *c.WEvent) void {
    if (event.type == c.MappingNotify) {
        _ = c.XRefreshKeyboardMapping(&event.x11.xmapping);
        return;
    }
    // Input methods want some of the keys
    if (c.XFilterEvent(&event.x11, c.None) != 0) return;
    dispatch(event);
}

/// Those that have arrived until now, but not what comes meanwhile.
export fn wHandlePendingEvents() void {
    _ = c.XSync(c.dpy, c.False);
    var count = wPendingEvents();
    while (count > 0 and wPendingEvents() != 0) : (count -= 1) {
        var event: c.WEvent = undefined;
        wNextEvent(&event);
        wHandleEvent(&event);
    }
}

// Events for others

fn message(window: c.Window, kind: c.Atom, data: [5]c_long) c.XEvent {
    var event = std.mem.zeroes(c.XEvent);
    event.xclient = .{
        .type = c.ClientMessage,
        .display = c.dpy,
        .window = window,
        .message_type = kind,
        .format = 32,
        .data = .{ .l = data },
    };
    return event;
}

/// To the program that owns the window.
pub fn sendMessage(window: c.Window, kind: c.Atom, data: [5]c_long) void {
    var event = message(window, kind, data);
    _ = c.XSendEvent(c.dpy, window, c.False, c.NoEventMask, &event);
}

/// To everybody who watches the root window.
pub fn announce(root: c.Window, kind: c.Atom, data: [5]c_long) void {
    var event = message(root, kind, data);
    _ = c.XSendEvent(c.dpy, root, c.False, c.StructureNotifyMask, &event);
}

/// For a message that has come to a window of ours, but is for this one.
export fn wPassMessageOn(event: *const c.WEvent, window: c.Window) void {
    var x11 = event.x11;
    x11.xclient.window = window;
    _ = c.XSendEvent(c.dpy, window, c.False, c.NoEventMask, &x11);
}

/// The data has to be in the property already. None means that there is none.
pub fn answerSelection(request: *const c.XSelectionRequestEvent, property: c.Atom) void {
    var event = std.mem.zeroes(c.XEvent);
    event.xselection = .{
        .type = c.SelectionNotify,
        .display = c.dpy,
        .requestor = request.requestor,
        .selection = request.selection,
        .target = request.target,
        .property = property,
        .time = request.time,
    };
    _ = c.XSendEvent(c.dpy, request.requestor, c.False, c.NoEventMask, &event);
}
