//! Things to do later. The structures of the headers have a timer as a number,
//! which is 0 if there is none.

const c = @import("common.zig").c;
const handlers = @import("base").handlers;

pub const Timer = c.WTimer;

/// Calls the function once with the data, a pointer. It has to forget the timer then.
pub fn start(milliseconds: c_int, data: anytype, comptime function: fn (@TypeOf(data)) void) Timer {
    return @backingInt(handlers.addTimer(milliseconds, Callback(@TypeOf(data), function).call, data));
}

/// Calls it again and again until the timer is stopped.
pub fn repeat(milliseconds: c_int, data: anytype, comptime function: fn (@TypeOf(data)) void) Timer {
    return @backingInt(handlers.addRepeatingTimer(milliseconds, Callback(@TypeOf(data), function).call, data));
}

/// Also forgets it. Does nothing if there is none.
pub fn stop(timer: *Timer) void {
    if (timer.* != 0) handlers.deleteTimer(@fromBackingInt(timer.*));
    timer.* = 0;
}

fn Callback(comptime Data: type, comptime function: fn (Data) void) type {
    return struct {
        fn call(data: handlers.Pointer) callconv(.c) void {
            function(@ptrCast(@alignCast(data)));
        }
    };
}
