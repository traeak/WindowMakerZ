//! What the Zig files of WPrefs share.

const std = @import("std");

/// The headers.
pub const c = @import("c");

/// C code may free this memory with wfree() or free().
pub const gpa = std.heap.c_allocator;

pub fn oom() noreturn {
    fatal(@src(), "out of memory", .{});
    c.exit(1);
}

extern "c" fn gettext(text: [*:0]const u8) [*:0]const u8;

/// Translates a message.
pub fn tr(text: [*:0]const u8) [:0]const u8 {
    return std.mem.span(gettext(text));
}

extern "c" fn dgettext(domain: [*:0]const u8, text: [*:0]const u8) [*:0]const u8;

/// For those that WINGs has as well, with its translations.
pub fn wingsText(text: [*:0]const u8) [:0]const u8 {
    return std.mem.span(dgettext("WINGs", text));
}

/// Marks a text that wingsText() gets later, for xgettext.
pub fn forWings(comptime text: [:0]const u8) [:0]const u8 {
    return text;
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

pub fn fatal(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, c.WMESSAGE_TYPE_FATAL, format, args);
}

/// The caller has to free it. The format is that of printf().
pub fn print(format: [*:0]const u8, args: anytype) error{OutOfMemory}![:0]u8 {
    const n = @call(.auto, c.snprintf, .{ @as([*c]u8, null), @as(usize, 0), format } ++ args);
    const result = try gpa.allocSentinel(u8, @intCast(n), 0);
    _ = @call(.auto, c.snprintf, .{ @as([*c]u8, result.ptr), result.len + 1, format } ++ args);
    return result;
}

fn send(src: std.builtin.SourceLocation, kind: c_int, format: [*:0]const u8, args: anytype) void {
    @call(.auto, c.__wmessage, .{ src.fn_name.ptr, src.file.ptr, @as(c_int, @intCast(src.line)), kind, format } ++ args);
}
