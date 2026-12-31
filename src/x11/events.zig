//! The events that the server has sent, in the order in which they came. Whoever
//! waits here keeps the timers, the idle handlers and the signals going.
//!
//! Loops that follow the pointer take some kinds of events out of their order; the
//! others stay until somebody asks for them.

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const c = common.c;
const dispatch = @import("dispatch.zig").dispatch;
const handlers = @import("base").handlers;

/// What happened, for everybody outside of x11/. Fields that the kind of event does not have are 0.
/// The numbers for the types, the buttons and the modifiers are those of X, which other systems
/// can use as well.
pub const Event = struct {
    type: c_int,
    /// By another program, or passed on by us.
    send_event: bool = false,
    /// The one that gets the event.
    window: c.Window = c.None,
    root: c.Window = c.None,
    /// The one in it that has the pointer.
    subwindow: c.Window = c.None,
    time: c.Time = 0,
    /// In the window.
    x: c_int = 0,
    y: c_int = 0,
    /// On the screen.
    x_root: c_int = 0,
    y_root: c_int = 0,
    /// Modifiers and buttons before the event.
    state: c_uint = 0,
    button: c_uint = 0,
    keycode: c_uint = 0,
    /// Why the pointer or the focus moved.
    mode: c_int = 0,
    detail: c_int = 0,
    /// How many of the same kind follow.
    count: c_int = 0,
    message_type: c.Atom = c.None,
    format: c_int = 0,
    data: Data = .{ .l = @splat(0) },
    /// Only for x11/. Other changes to an event do not get here.
    x11: c.XEvent,

    pub const Data = extern union {
        b: [20]u8,
        l: [5]c_long,
    };
};

/// What we have asked for goes to the server now, and not only when we wait for
/// something.
pub fn wSendRequests() void {
    _ = c.XFlush(display.dpy);
}

/// Returns when the server has done everything that we have asked for. All the events
/// that come from it have arrived then.
pub fn wWaitForServer() void {
    _ = c.XSync(display.dpy, c.False);
}

/// How many there are. Does not wait.
pub fn wPendingEvents() c_int {
    return c.XPending(display.dpy);
}

/// The oldest one, or the next to come.
pub fn wNextEvent(event: *Event) void {
    handlers.checkTimers();
    while (c.XPending(display.dpy) == 0) {
        while (!arrives(null, false) and handlers.checkIdle()) handlers.checkTimers();
        // Some may have arrived meanwhile
        _ = arrives(null, true);
        handlers.checkTimers();
    }
    next(event);
}

/// The oldest one that the mask selects, or the next to come.
pub fn wWaitForEvent(mask: c_long, event: *Event) void {
    const always = true;
    _ = wWaitForEventWhile(&always, mask, null, event);
}

/// Also takes those of another type, which may have no mask. Returns false if a timer has
/// changed the condition meanwhile.
pub fn wWaitForEventWhile(condition: *const bool, mask: c_long, kind: ?c_int, event: *Event) bool {
    const wanted: Wanted = .{ .mask = mask, .kind = kind };
    handlers.checkTimers();
    while (condition.*) {
        if (wanted.take(event)) return true;
        while (!arrives(wanted, false) and handlers.checkIdle()) handlers.checkTimers();
        if (wanted.take(event)) return true;
        if (!condition.*) break;
        _ = arrives(wanted, true);
        handlers.checkTimers();
    }
    return false;
}

const Wanted = struct {
    mask: c_long,
    kind: ?c_int,

    fn take(wanted: Wanted, event: *Event) bool {
        if (wTakeEventOf(wanted.mask, c.None, event)) return true;
        return wTakeEvent(wanted.kind orelse return false, c.None, event);
    }
};

/// Whether there is one. If it has to wait, it also returns when a timer is due,
/// or when something else than the server wants attention.
fn arrives(which: ?Wanted, wait: bool) bool {
    // All of them send our requests if there is no event yet, so we do not need an answer
    if (which) |wanted| {
        var event: Event = undefined;
        if (wanted.take(&event)) {
            putBack(&event.x11);
            return true;
        }
    } else if (c.XPending(display.dpy) != 0) return true;
    return waitForInput(wait);
}

/// For the main loop, which looks after the rest itself.
pub fn next(event: *Event) void {
    _ = c.XNextEvent(display.dpy, &event.x11);
    describe(event);
}

pub fn waitForInput(wait: bool) bool {
    return handlers.waitForInput(wait, c.XConnectionNumber(display.dpy));
}

/// The oldest one of this type for this window, or for any if it is None. Does
/// not wait. The event stays as it is if there is none.
pub fn wTakeEvent(kind: c_int, window: c.Window, event: *Event) bool {
    var found: c.XEvent = undefined;
    if (!take(kind, window, &found)) return false;
    event.x11 = found;
    describe(event);
    return true;
}

/// The same with a mask.
pub fn wTakeEventOf(mask: c_long, window: c.Window, event: *Event) bool {
    var found: c.XEvent = undefined;
    const taken = if (window == c.None) c.XCheckMaskEvent(display.dpy, mask, &found) else c.XCheckWindowEvent(display.dpy, window, mask, &found);
    if (taken == 0) return false;
    event.x11 = found;
    describe(event);
    return true;
}

/// Like wTakeEvent(), for those that only X has.
pub fn take(kind: c_int, window: c.Window, event: *c.XEvent) bool {
    if (window == c.None) return c.XCheckTypedEvent(display.dpy, kind, event) != 0;
    return c.XCheckTypedWindowEvent(display.dpy, window, kind, event) != 0;
}

/// Fills in what everybody can use.
pub fn describe(event: *Event) void {
    const x11 = event.x11;
    event.* = .{
        .type = x11.type,
        .send_event = x11.xany.send_event != 0,
        .window = x11.xany.window,
        .x11 = x11,
    };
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
fn place(event: *Event, x11: anytype) void {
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
pub fn wTakeEventWithin(milliseconds: c_int, kind: c_int, window: c.Window, event: *Event) bool {
    const end = now() + milliseconds;
    while (!wTakeEvent(kind, window, event)) {
        const left = end - now();
        if (left <= 0) return false;
        var fds = [_]std.c.pollfd{.{ .fd = c.XConnectionNumber(display.dpy), .events = std.c.POLL.IN, .revents = 0 }};
        _ = std.c.poll(&fds, fds.len, @intCast(left));
    }
    return true;
}

fn now() i64 {
    var time: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &time);
    return time.sec * 1000 + @divTrunc(time.nsec, 1_000_000);
}

/// It is the next one then. The count of an expose event may be another one.
pub fn wPutBackEvent(event: *const Event) void {
    var x11 = event.x11;
    if (x11.type == c.Expose) x11.xexpose.count = event.count;
    putBack(&x11);
}

pub fn putBack(event: *c.XEvent) void {
    _ = c.XPutBackEvent(display.dpy, event);
}

/// Lets everybody know whom it is for. May be called while another one is handled,
/// and may change it.
pub fn wHandleEvent(event: *Event) void {
    if (event.type == c.MappingNotify) {
        _ = c.XRefreshKeyboardMapping(&event.x11.xmapping);
        return;
    }
    // Input methods want some of the keys
    if (c.XFilterEvent(&event.x11, c.None) != 0) return;
    dispatch(event);
}

/// Those that have arrived until now, but not what comes meanwhile.
pub fn wHandlePendingEvents() void {
    _ = c.XSync(display.dpy, c.False);
    var count = wPendingEvents();
    while (count > 0 and wPendingEvents() != 0) : (count -= 1) {
        var event: Event = undefined;
        wNextEvent(&event);
        wHandleEvent(&event);
    }
}

// Events for others

fn message(window: c.Window, kind: c.Atom, data: [5]c_long) c.XEvent {
    var event = std.mem.zeroes(c.XEvent);
    event.xclient = .{
        .type = c.ClientMessage,
        .display = display.dpy,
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
    _ = c.XSendEvent(display.dpy, window, c.False, c.NoEventMask, &event);
}

/// To everybody who watches the root window.
pub fn announce(root: c.Window, kind: c.Atom, data: [5]c_long) void {
    var event = message(root, kind, data);
    _ = c.XSendEvent(display.dpy, root, c.False, c.StructureNotifyMask, &event);
}

/// For a message that has come to a window of ours, but is for this one.
pub fn wPassMessageOn(event: *const Event, window: c.Window) void {
    var x11 = event.x11;
    x11.xclient.window = window;
    _ = c.XSendEvent(display.dpy, window, c.False, c.NoEventMask, &x11);
}

/// The data has to be in the property already. None means that there is none.
pub fn answerSelection(request: *const c.XSelectionRequestEvent, property: c.Atom) void {
    var event = std.mem.zeroes(c.XEvent);
    event.xselection = .{
        .type = c.SelectionNotify,
        .display = display.dpy,
        .requestor = request.requestor,
        .selection = request.selection,
        .target = request.target,
        .property = property,
        .time = request.time,
    };
    _ = c.XSendEvent(display.dpy, request.requestor, c.False, c.NoEventMask, &event);
}
