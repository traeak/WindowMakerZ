//! Functions to call later: after some time, or when there is nothing to do.

const std = @import("std");
const cast = @import("cast").cast;
const common = @import("common.zig");
const gpa = common.gpa;
const oom = common.oom;

const Pointer = ?*anyopaque;
const Callback = fn (data: Pointer) callconv(.c) void;

/// WMHandlerID. They are never used again, so that it does no harm to delete
/// a handler that is already gone.
const Id = enum(usize) {
    none = 0,
    _,

    var last: usize = 0;

    fn new() Id {
        last += 1;
        return @fromBackingInt(@intCast(last));
    }
};

const Timer = struct {
    id: Id,
    callback: *const Callback,
    data: Pointer,
    /// In milliseconds, on the clock of now()
    when: i64,
    /// Null if it is called only once.
    interval: ?i64,
    running: bool = false,
};

/// Sorted by time.
var timers: std.ArrayList(Timer) = .empty;

/// It does not jump when somebody sets the time.
fn now() i64 {
    return std.Io.Timestamp.now(common.io, .awake).toMilliseconds();
}

fn insert(timer: Timer) void {
    var i = timers.items.len;
    while (i > 0 and timers.items[i - 1].when > timer.when) i -= 1;
    timers.insert(gpa, i, timer) catch oom();
}

fn find(id: Id) ?usize {
    for (timers.items, 0..) |timer, i| if (timer.id == id) return i;
    return null;
}

fn add(delay: c_int, interval: ?i64, callback: *const Callback, data: Pointer) Id {
    const id: Id = .new();
    insert(.{ .id = id, .callback = callback, .data = data, .when = now() + delay, .interval = interval });
    return id;
}

export fn WMAddTimerHandler(milliseconds: c_int, callback: *const Callback, data: Pointer) Id {
    return add(milliseconds, null, callback, data);
}

/// It is called again and again until it is deleted.
export fn WMAddPersistentTimerHandler(milliseconds: c_int, callback: *const Callback, data: Pointer) Id {
    return add(milliseconds, if (milliseconds > 0) milliseconds else null, callback, data);
}

export fn WMDeleteTimerHandler(id: Id) void {
    if (find(id)) |i| _ = timers.orderedRemove(i);
}

/// Deletes only the first one with the data.
export fn WMDeleteTimerWithClientData(data: Pointer) void {
    if (data == null) return;
    for (timers.items, 0..) |timer, i| if (timer.data == data) {
        _ = timers.orderedRemove(i);
        return;
    };
}

/// Calls the timers whose time has come. The functions may add and delete
/// timers, and may also get here again, for example with a dialog.
export fn W_CheckTimerHandlers() void {
    if (timers.items.len > 0) runTimers(now());
}

fn runTimers(time: i64) void {
    while (true) {
        const timer = for (timers.items) |*timer| {
            if (timer.when >= time) return;
            if (!timer.running) break timer;
        } else return;
        timer.running = true;
        const id = timer.id;
        timer.callback(timer.data);

        // It may be somewhere else by now, or gone
        var done = timers.orderedRemove(find(id) orelse continue);
        done.when = time + (done.interval orelse continue);
        done.running = false;
        insert(done);
    }
}

/// How long the next timer has to wait, in milliseconds, or -1 without one.
fn timeout() c_int {
    for (timers.items) |timer| {
        // It is called when its time is over
        if (!timer.running) return cast(c_int, std.math.clamp(timer.when + 1 - now(), 0, std.time.ms_per_hour));
    }
    return -1;
}

const IdleHandler = struct { id: Id, callback: *const Callback, data: Pointer };
var idle_handlers: std.ArrayList(IdleHandler) = .empty;

/// It is called once.
export fn WMAddIdleHandler(callback: *const Callback, data: Pointer) Id {
    const id: Id = .new();
    idle_handlers.append(gpa, .{ .id = id, .callback = callback, .data = data }) catch oom();
    return id;
}

export fn WMDeleteIdleHandler(id: Id) void {
    for (idle_handlers.items, 0..) |handler, i| if (handler.id == id) {
        _ = idle_handlers.orderedRemove(i);
        return;
    };
}

/// Calls the handlers that are there now. Returns if they have added others.
export fn W_CheckIdleHandlers() c_int {
    const newest = Id.last;
    while (idle_handlers.items.len > 0 and @backingInt(idle_handlers.items[0].id) <= newest) {
        const handler = idle_handlers.orderedRemove(0);
        handler.callback(handler.data);
    }
    return @intFromBool(idle_handlers.items.len > 0);
}

const InputCallback = fn (fd: c_int) callconv(.c) void;
const Input = struct { fd: c_int, callback: *const InputCallback };
/// Besides the connection to the X server.
const max_inputs = 4;
var inputs_buffer: [max_inputs]Input = undefined;
var inputs: std.ArrayList(Input) = .initBuffer(&inputs_buffer);

/// The callback has to read what is there, or the wait does not wait any more.
export fn W_AddInputHandler(fd: c_int, callback: *const InputCallback) void {
    inputs.appendAssumeCapacity(.{ .fd = fd, .callback = callback });
}

export fn W_DeleteInputHandler(fd: c_int) void {
    for (inputs.items, 0..) |input, i| if (input.fd == fd) {
        _ = inputs.orderedRemove(i);
        return;
    };
}

/// Returns if there is something to read. Otherwise it waits for that, until
/// it is time for the next timer, a signal comes or an input handler was called.
export fn W_WaitForInput(wait: c_int, fd: c_int) c_int {
    const POLL = std.c.POLL;
    var fds: [1 + max_inputs]std.c.pollfd = undefined;
    const n = 1 + inputs.items.len;
    fds[0] = .{ .fd = fd, .events = POLL.IN, .revents = 0 };
    for (fds[1..n], inputs.items) |*entry, input| entry.* = .{ .fd = input.fd, .events = POLL.IN, .revents = 0 };

    if (std.c.poll(&fds, @intCast(n), if (wait != 0) timeout() else 0) <= 0) return 0;
    for (fds[1..n]) |entry| {
        if (entry.revents == 0) continue;
        // An earlier callback may have deleted it
        for (inputs.items) |input| if (input.fd == entry.fd) {
            input.callback(input.fd);
            break;
        };
    }
    return @intFromBool(fds[0].revents != 0);
}

const testing = std.testing;

const recorder = struct {
    var log: [32]u8 = undefined;
    var len: usize = 0;
    var id: Id = .none;

    fn record(data: Pointer) callconv(.c) void {
        const letter: *const u8 = @ptrCast(data.?);
        log[len] = letter.*;
        len += 1;
    }

    fn deleteItself(data: Pointer) callconv(.c) void {
        record(data);
        WMDeleteTimerHandler(id);
    }

    fn nested(data: Pointer) callconv(.c) void {
        record(data);
        runTimers(now() + 100);
        _ = WMAddIdleHandler(&record, data);
        W_CheckTimerHandlers();
    }

    fn expect(expected: []const u8) !void {
        defer len = 0;
        try testing.expectEqualStrings(expected, log[0..len]);
    }
};

test "timers" {
    defer timers.clearAndFree(gpa);
    defer idle_handlers.clearAndFree(gpa);
    var a: u8 = 'a';
    var b: u8 = 'b';
    var c: u8 = 'c';
    try testing.expectEqual(-1, timeout());
    const start = now();
    _ = WMAddTimerHandler(2000, &recorder.record, &b);
    _ = WMAddTimerHandler(1000, &recorder.record, &a);
    recorder.id = WMAddPersistentTimerHandler(3000, &recorder.record, &c);
    try testing.expect(timeout() > 900 and timeout() <= 1001);
    runTimers(start);
    try recorder.expect("");
    runTimers(start + 5000);
    try recorder.expect("abc");
    runTimers(start + 7000);
    try recorder.expect("");
    runTimers(start + 9000);
    try recorder.expect("c");
    WMDeleteTimerHandler(recorder.id);
    WMDeleteTimerHandler(recorder.id);
    WMDeleteTimerHandler(.none);
    try testing.expectEqual(0, timers.items.len);

    // Without the time to run for a deleted one
    recorder.id = WMAddPersistentTimerHandler(1, &recorder.deleteItself, &a);
    _ = WMAddTimerHandler(1, &recorder.record, &b);
    WMDeleteTimerWithClientData(&b);
    runTimers(now() + 100);
    try recorder.expect("a");
    try testing.expectEqual(0, timers.items.len);
}

test "a timer that handles events" {
    defer timers.clearAndFree(gpa);
    defer idle_handlers.clearAndFree(gpa);
    var a: u8 = 'a';
    var b: u8 = 'b';
    _ = WMAddTimerHandler(1, &recorder.nested, &a);
    _ = WMAddTimerHandler(2, &recorder.record, &b);
    runTimers(now() + 100);
    try recorder.expect("ab");
    try testing.expectEqual(0, timers.items.len);
    try testing.expectEqual(0, W_CheckIdleHandlers());
    try recorder.expect("a");
}
