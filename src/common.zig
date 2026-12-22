//! What the Zig files of the window manager share.

const std = @import("std");
const builtin = @import("builtin");

/// The headers of the window manager.
pub const c = @import("c");
pub const cast = @import("cast").cast;

/// C code may free this memory with wfree() or free().
pub const gpa = std.heap.c_allocator;

pub fn oom() noreturn {
    fatal(@src(), "out of memory", .{});
    std.process.exit(1);
}

extern "c" fn gettext(text: [*:0]const u8) [*:0]const u8;

/// Translates a message.
pub const tr = gettext;

/// The format and the arguments are those of printf().
pub fn message(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, c.WMESSAGE_TYPE_MESSAGE, format, args);
}

pub fn warning(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, c.WMESSAGE_TYPE_WARNING, format, args);
}

pub fn err(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, c.WMESSAGE_TYPE_ERROR, format, args);
}

pub fn fatal(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, c.WMESSAGE_TYPE_FATAL, format, args);
}

fn send(src: std.builtin.SourceLocation, kind: c_int, format: [*:0]const u8, args: anytype) void {
    @call(.auto, c.__wmessage, .{ src.fn_name.ptr, src.file.ptr, cast(c_int, src.line), kind, format } ++ args);
}
