//! Waits for events, and calls the timers of WUtil in the meantime.

const common = @import("../common.zig");
const c = common.c;

extern fn W_CheckTimerHandlers() void;
extern fn W_WaitForInput(wait: c_int, fd: c_int) c_int;

pub fn nextEvent(display: *c.Display) c.XEvent {
    W_CheckTimerHandlers();
    while (c.XPending(display) == 0) {
        // Sends what the timers have drawn, and also takes the events that came until then
        _ = c.XSync(display, c.False);
        if (c.XPending(display) != 0) break;
        _ = W_WaitForInput(c.True, c.XConnectionNumber(display));
        W_CheckTimerHandlers();
    }
    var event: c.XEvent = undefined;
    _ = c.XNextEvent(display, &event);
    return event;
}
