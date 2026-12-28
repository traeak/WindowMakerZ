//! Waits for events. Timers run meanwhile.

const common = @import("common.zig");
const c = common.c;

// Of WUtil, but in no public header
extern "c" fn W_CheckTimerHandlers() void;
extern "c" fn W_CheckIdleHandlers() c_int;
extern "c" fn W_WaitForInput(wait: c_int, descriptor: c_int) c_int;

/// Returns the next event. Everything that waits for one has to use this.
pub fn next(display: *c.Display) c.XEvent {
    W_CheckTimerHandlers();
    while (c.XPending(display) == 0) {
        // Those that are for when there is nothing else to do
        while (W_CheckIdleHandlers() != 0 and c.XPending(display) == 0) W_CheckTimerHandlers();
        // They may have read events, or written something that has to be sent
        if (c.XPending(display) == 0) _ = W_WaitForInput(c.True, c.XConnectionNumber(display));
        W_CheckTimerHandlers();
    }
    var event: c.XEvent = undefined;
    _ = c.XNextEvent(display, &event);
    return event;
}
