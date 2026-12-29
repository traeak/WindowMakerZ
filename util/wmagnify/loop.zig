//! Waits for events, and calls the timers in the meantime.

const common = @import("../common.zig");
const handlers = @import("base").handlers;
const c = common.c;

pub fn nextEvent(display: *c.Display) c.XEvent {
    handlers.checkTimers();
    while (c.XPending(display) == 0) {
        // Sends what the timers have drawn, and also takes the events that came until then
        _ = c.XSync(display, c.False);
        if (c.XPending(display) != 0) break;
        _ = handlers.waitForInput(true, c.XConnectionNumber(display));
        handlers.checkTimers();
    }
    var event: c.XEvent = undefined;
    _ = c.XNextEvent(display, &event);
    return event;
}
