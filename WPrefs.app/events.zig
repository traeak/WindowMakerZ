//! Waits for events. Timers run meanwhile.

const common = @import("common.zig");
const c = common.c;

/// Returns the next event. Everything that waits for one has to use this.
pub fn next(display: *c.Display) c.XEvent {
    c.W_CheckTimerHandlers();
    while (c.XPending(display) == 0) {
        // Those that are for when there is nothing else to do
        while (c.W_CheckIdleHandlers() != 0 and c.XPending(display) == 0) c.W_CheckTimerHandlers();
        // They may have read events, or written something that has to be sent
        if (c.XPending(display) == 0) _ = c.W_WaitForInput(c.True, c.XConnectionNumber(display));
        c.W_CheckTimerHandlers();
    }
    var event: c.XEvent = undefined;
    _ = c.XNextEvent(display, &event);
    return event;
}
