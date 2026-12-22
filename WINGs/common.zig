//! What the files of WUtil share.

const std = @import("std");
const builtin = @import("builtin");
const cast = @import("cast").cast;

/// C code may free this memory with wfree() or free(). The tests look for leaks.
pub const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

pub const oom = @import("memory.zig").exhausted;

/// It starts no threads and leaves the signal handlers alone, so the C code
/// does not have to know about it.
pub const io = std.Io.Threaded.global_single_threaded.io();

extern "c" fn dgettext(domain: [*:0]const u8, text: [*:0]const u8) [*:0]const u8;

/// Translates a message.
pub fn tr(text: [*:0]const u8) [*:0]const u8 {
    return dgettext("WINGs", text);
}

const message_zig = @import("message.zig");

/// The format and the arguments are those of printf().
pub fn warning(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, .warning, format, args);
}

pub fn err(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, .@"error", format, args);
}

pub fn fatal(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, .fatal, format, args);
}

pub fn message(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, .message, format, args);
}

fn send(src: std.builtin.SourceLocation, kind: message_zig.Kind, format: [*:0]const u8, args: anytype) void {
    if (builtin.is_test) return;
    @call(.auto, message_zig.__wmessage, .{ src.fn_name.ptr, src.file.ptr, cast(c_int, src.line), kind, format } ++ args);
}
