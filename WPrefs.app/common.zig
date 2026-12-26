//! What the Zig files of WPrefs share.

const std = @import("std");

/// The headers.
pub const c = @import("c");

/// C code may free this memory with wfree() or free().
pub const gpa = std.heap.c_allocator;

pub fn oom() noreturn {
    send(@src(), c.WMESSAGE_TYPE_FATAL, "out of memory", .{});
    c.exit(1);
}

extern "c" fn gettext(text: [*:0]const u8) [*:0]const u8;

/// Translates a message.
pub fn tr(text: [*:0]const u8) [:0]const u8 {
    return std.mem.span(gettext(text));
}

/// Marks a text that tr() gets later, for xgettext.
pub fn N_(comptime text: [:0]const u8) [:0]const u8 {
    return text;
}

/// The format and the arguments are those of printf().
pub fn warning(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, c.WMESSAGE_TYPE_WARNING, format, args);
}

pub fn failure(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, c.WMESSAGE_TYPE_ERROR, format, args);
}

fn send(src: std.builtin.SourceLocation, kind: c_int, format: [*:0]const u8, args: anytype) void {
    @call(.auto, c.__wmessage, .{ src.fn_name.ptr, src.file.ptr, @as(c_int, @intCast(src.line)), kind, format } ++ args);
}
