//! While the user resizes a window, we could tell its program new sizes faster than it can
//! draw them. With _NET_WM_SYNC_REQUEST it says when it is done: it has a counter in the
//! server, and sets that to the number that we have sent before the new size.

const common = @import("../common.zig");
const display = @import("display.zig");
const errors = @import("errors.zig");
const events = @import("events.zig");
const ewmh = @import("../ewmh.zig");
const global = @import("../global.zig");
const properties = @import("properties.zig");
const timers = @import("../timers.zig");
const windows = @import("../window.zig");
const c = common.c;

/// For the program that has not drawn yet, in milliseconds. After that we do not wait anymore.
const patience = 1000;

pub const Pace = struct {
    window: *const windows.Window,
    counter: c.XSyncCounter = c.None,
    /// Tells us when the counter gets there. None if we do not wait for the program.
    alarm: c.XSyncAlarm = c.None,
    last: i64 = 0,
    is_drawing: bool = false,
    timer: timers.Timer = 0,

    /// For programs that do not know it, nothing has to wait.
    pub fn start(window: *const windows.Window) Pace {
        var pace: Pace = .{ .window = window };
        if (!global.xext.sync.supported or !window.protocols.SYNC_REQUEST) return pace;
        const numbers = properties.wGetNumbers(window.client_win, ewmh.atom(.wm_sync_request_counter), c.XA_CARDINAL, 1, null) orelse return pace;
        defer common.free(numbers);
        // Some have a second one, for more than this
        pace.counter = @bitCast(numbers[0]);

        var value: c.XSyncValue = undefined;
        var attributes: c.XSyncAlarmAttributes = undefined;
        errors.wExpectErrors();
        const known = c.XSyncQueryCounter(display.dpy, pace.counter, &value) != 0;
        if (known) {
            pace.last = numberOf(value);
            pace.describe(&attributes, pace.last +% 1);
            pace.alarm = c.XSyncCreateAlarm(display.dpy, what, &attributes);
        }
        if (errors.wHaveErrors() or !known) pace.alarm = c.None;
        return pace;
    }

    const what = c.XSyncCACounter | c.XSyncCAValueType | c.XSyncCAValue | c.XSyncCATestType | c.XSyncCADelta | c.XSyncCAEvents;

    fn describe(pace: *const Pace, attributes: *c.XSyncAlarmAttributes, number: i64) void {
        attributes.trigger.counter = pace.counter;
        attributes.trigger.value_type = c.XSyncAbsolute;
        attributes.trigger.wait_value = valueOf(number);
        attributes.trigger.test_type = c.XSyncPositiveComparison;
        attributes.delta = valueOf(0);
        attributes.events = c.True;
    }

    /// Call this right before the program gets another size.
    pub fn announce(pace: *Pace) void {
        if (pace.alarm == c.None) return;
        pace.last +%= 1;
        var attributes: c.XSyncAlarmAttributes = undefined;
        pace.describe(&attributes, pace.last);
        _ = c.XSyncChangeAlarm(display.dpy, pace.alarm, what, &attributes);
        const value = valueOf(pace.last);
        events.sendMessage(pace.window.client_win, global.atom.wm.protocols, .{
            @bitCast(ewmh.atom(.wm_sync_request)),
            @bitCast(global.timestamp.last_event),
            value.lo,
            value.hi,
            0,
        });
        pace.is_drawing = true;
        timers.stop(&pace.timer);
        pace.timer = timers.start(patience, pace, giveUp);
    }

    /// Like wWaitForEvent(). Returns false instead when the program is done, or when we do not
    /// wait for it anymore.
    pub fn wait(pace: *Pace, mask: c_long, event: *events.Event) bool {
        if (!pace.is_drawing) {
            events.wWaitForEvent(mask, event);
            return true;
        }
        const done = global.xext.sync.event_base + c.XSyncAlarmNotify;
        while (events.wWaitForEventWhile(&pace.is_drawing, mask, done, event)) {
            if (event.type != done) return true;
            const alarm: *const c.XSyncAlarmNotifyEvent = @ptrCast(&event.x11);
            // It may be from the last drag
            if (alarm.alarm != pace.alarm or numberOf(alarm.counter_value) < pace.last) continue;
            pace.is_drawing = false;
            timers.stop(&pace.timer);
        }
        return false;
    }

    fn giveUp(pace: *Pace) void {
        pace.timer = 0;
        pace.stop();
    }

    pub fn stop(pace: *Pace) void {
        timers.stop(&pace.timer);
        pace.is_drawing = false;
        if (pace.alarm == c.None) return;
        // The server removes it itself if the program is gone
        errors.wExpectErrors();
        _ = c.XSyncDestroyAlarm(display.dpy, pace.alarm);
        _ = errors.wHaveErrors();
        pace.alarm = c.None;
    }
};

fn numberOf(value: c.XSyncValue) i64 {
    return @as(i64, value.hi) << 32 | value.lo;
}

fn valueOf(number: i64) c.XSyncValue {
    return .{ .hi = @truncate(number >> 32), .lo = @truncate(@as(u64, @bitCast(number))) };
}
