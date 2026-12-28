//! Waits for events. Timers run meanwhile.

const handlers = @import("base").handlers;
const c = @import("common.zig").c;

/// Returns the next event. Everything that waits for one has to use this.
pub fn next(display: *c.Display) c.XEvent {
    handlers.checkTimers();
    while (c.XPending(display) == 0) {
        _ = handlers.waitForInput(true, c.XConnectionNumber(display));
        handlers.checkTimers();
    }
    var event: c.XEvent = undefined;
    _ = c.XNextEvent(display, &event);
    return event;
}
