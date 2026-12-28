//! wmalloc() and its relatives. The memory comes from malloc(), so that C code
//! can use free() on it.

const std = @import("std");
const builtin = @import("builtin");
const common = @import("common.zig");

const AbortHandler = fn (dump_core: c_int) callconv(.c) void;

var abort_handler: ?*const AbortHandler = null;

/// The handler is for leaving the desktop in order before the program ends.
export fn wsetabort(handler: ?*const AbortHandler) void {
    abort_handler = handler;
}

/// Nobody recovers from this.
pub fn exhausted() noreturn {
    if (builtin.is_test) @panic("virtual memory exhausted");
    common.fatal(@src(), "virtual memory exhausted", .{});
    if (abort_handler) |handler| {
        // It may run out of memory as well
        abort_handler = null;
        handler(0);
    }
    std.c.exit(1);
}

/// For the modules that WUtil shares with programs in Zig.
export fn wexhausted() noreturn {
    exhausted();
}

/// The memory is filled with zeros.
pub export fn wmalloc(size: usize) *anyopaque {
    return std.c.calloc(1, @max(size, 1)) orelse exhausted();
}

export fn wrealloc(old: ?*anyopaque, size: usize) ?*anyopaque {
    if (old == null) return wmalloc(size);
    if (size == 0) {
        wfree(old);
        return null;
    }
    return std.c.realloc(old, size) orelse exhausted();
}

pub export fn wfree(memory: ?*anyopaque) void {
    std.c.free(memory);
}

/// How many times each pointer was retained.
var retained: std.AutoHashMapUnmanaged(*anyopaque, u32) = .empty;

export fn wretain(memory: *anyopaque) *anyopaque {
    const entry = retained.getOrPutValue(common.gpa, memory, 0) catch exhausted();
    entry.value_ptr.* += 1;
    return memory;
}

/// Frees the memory if it was the last reference.
export fn wrelease(memory: *anyopaque) void {
    const count = retained.getPtr(memory) orelse {
        common.warning(@src(), "trying to release unexisting data %p", .{memory});
        return;
    };
    count.* -= 1;
    if (count.* > 0) return;
    _ = retained.remove(memory);
    wfree(memory);
}

test "memory is zeroed, and can grow and go away" {
    const memory: [*]u8 = @ptrCast(wmalloc(8));
    try std.testing.expectEqualSlices(u8, &@as([8]u8, @splat(0)), memory[0..8]);
    memory[7] = 7;
    const larger: [*]u8 = @ptrCast(wrealloc(memory, 4000).?);
    try std.testing.expectEqual(7, larger[7]);
    try std.testing.expectEqual(null, wrealloc(larger, 0));
}

test "retained memory" {
    defer retained.deinit(common.gpa);
    const memory = wmalloc(1);
    _ = wretain(memory);
    _ = wretain(memory);
    wrelease(memory);
    try std.testing.expectEqual(1, retained.get(memory).?);
    wrelease(memory);
    try std.testing.expectEqual(null, retained.get(memory));
}
