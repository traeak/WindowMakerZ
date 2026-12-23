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

/// How many there are. Does not wait.
pub export fn wPendingEvents() c_int {
    return c.XPending(c.dpy);
}

/// The oldest one, or the next to come.
pub export fn wNextEvent(event: *c.XEvent) void {
    W_CheckTimerHandlers();
    while (c.XPending(c.dpy) == 0) {
        while (!arrives(null, false) and W_CheckIdleHandlers() != 0) W_CheckTimerHandlers();
        // Some may have arrived meanwhile
        _ = arrives(null, true);
        W_CheckTimerHandlers();
    }
    _ = c.XNextEvent(c.dpy, event);
}

/// The oldest one that the mask selects, or the next to come.
export fn wWaitForEvent(mask: c_long, event: *c.XEvent) void {
    W_CheckTimerHandlers();
    while (c.XCheckMaskEvent(c.dpy, mask, event) == 0) {
        while (!arrives(mask, false) and W_CheckIdleHandlers() != 0) W_CheckTimerHandlers();
        if (c.XCheckMaskEvent(c.dpy, mask, event) != 0) return;
        _ = arrives(mask, true);
        W_CheckTimerHandlers();
    }
}

/// Whether there is one. If it has to wait, it also returns when a timer is due,
/// or when something else than the server wants attention.
fn arrives(mask: ?c_long, wait: bool) bool {
    _ = c.XSync(c.dpy, c.False);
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
pub fn next(event: *c.XEvent) void {
    _ = c.XNextEvent(c.dpy, event);
}

pub fn waitForInput(wait: bool) bool {
    return W_WaitForInput(@intFromBool(wait), c.XConnectionNumber(c.dpy)) != 0;
}

/// The oldest one of this type for this window, or for any if it is None. Does
/// not wait.
pub export fn wTakeEvent(kind: c_int, window: c.Window, event: *c.XEvent) c.Bool {
    if (window == c.None) return c.XCheckTypedEvent(c.dpy, kind, event);
    return c.XCheckTypedWindowEvent(c.dpy, window, kind, event);
}

/// The same with a mask.
pub export fn wTakeEventOf(mask: c_long, window: c.Window, event: *c.XEvent) c.Bool {
    if (window == c.None) return c.XCheckMaskEvent(c.dpy, mask, event);
    return c.XCheckWindowEvent(c.dpy, window, mask, event);
}

/// The same as wTakeEvent, but waits for so many milliseconds. Nothing else
/// happens meanwhile.
export fn wTakeEventWithin(milliseconds: c_int, kind: c_int, window: c.Window, event: *c.XEvent) c.Bool {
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

/// It is the next one then.
pub export fn wPutBackEvent(event: *c.XEvent) void {
    _ = c.XPutBackEvent(c.dpy, event);
}

/// Lets everybody know whom it is for. May be called while another one is handled,
/// and may change it.
pub export fn wHandleEvent(event: *c.XEvent) void {
    if (event.type == c.MappingNotify) {
        _ = c.XRefreshKeyboardMapping(&event.xmapping);
        return;
    }
    // Input methods want some of the keys
    if (c.XFilterEvent(event, c.None) != 0) return;
    dispatch(event);
}

/// Those that have arrived until now, but not what comes meanwhile.
export fn wHandlePendingEvents() void {
    _ = c.XSync(c.dpy, c.False);
    var count = wPendingEvents();
    while (count > 0 and wPendingEvents() != 0) : (count -= 1) {
        var event: c.XEvent = undefined;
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
export fn wPassMessageOn(event: *c.XEvent, window: c.Window) void {
    event.xclient.window = window;
    _ = c.XSendEvent(c.dpy, window, c.False, c.NoEventMask, event);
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
