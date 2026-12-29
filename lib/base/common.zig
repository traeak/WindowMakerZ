//! What the files of this module share.

const std = @import("std");
const builtin = @import("builtin");
const cast = @import("cast").cast;
const config = @import("config");
const message_zig = @import("message.zig");

/// C code may free this memory with wfree() or free(). The tests look for leaks.
pub const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

/// It starts no threads and leaves the signal handlers alone, so the C code
/// does not have to know about it.
pub const io = std.Io.Threaded.global_single_threaded.io();

extern "c" fn bindtextdomain(domain: [*:0]const u8, dir: [*:0]const u8) ?[*:0]const u8;
extern "c" fn bind_textdomain_codeset(domain: [*:0]const u8, codeset: [*:0]const u8) ?[*:0]const u8;
extern "c" fn dgettext(domain: [*:0]const u8, text: [*:0]const u8) [*:0]const u8;

/// Has to be first: the language, and argv[0] for the messages.
pub fn start(program: [*:0]const u8) void {
    _ = std.c.setlocale(.ALL, "");
    if (@hasDecl(config, "I18N")) {
        _ = bindtextdomain("WINGs", std.c.getenv("NLSPATH") orelse config.LOCALEDIR);
        _ = bind_textdomain_codeset("WINGs", "UTF-8");
    }
    message_zig.program = program;
}

/// Translates a message.
pub fn tr(text: [*:0]const u8) [*:0]const u8 {
    return dgettext("WINGs", text);
}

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
    @call(.auto, message_zig.send, .{ src.fn_name.ptr, src.file.ptr, cast(c_int, src.line), kind, format } ++ args);
}

pub const AbortHandler = fn (dump_core: c_int) callconv(.c) void;
var abort_handler: ?*const AbortHandler = null;

/// The handler is for leaving the desktop in order before the program ends.
pub fn setAbortHandler(handler: ?*const AbortHandler) void {
    abort_handler = handler;
}

/// Nobody recovers from this.
pub fn exhausted() noreturn {
    if (builtin.is_test) @panic("virtual memory exhausted");
    fatal(@src(), "virtual memory exhausted", .{});
    if (abort_handler) |handler| {
        // It may run out of memory as well
        abort_handler = null;
        handler(0);
    }
    std.c.exit(1);
}

pub const oom = exhausted;

/// More than ten minutes must be a mistake, and does not wait at all.
pub fn sleep(microseconds: c_uint) void {
    if (microseconds > 10 * std.time.us_per_min) return;
    io.sleep(.fromMicroseconds(microseconds), .awake) catch {};
}

/// Copies as much as fits, with the zero. It has no half letters of UTF-8 at the end.
pub fn cut(buffer: []u8, text: []const u8) [:0]u8 {
    const len = if (text.len < buffer.len) text.len else wholeLetters(text, buffer.len - 1);
    @memcpy(buffer[0..len], text[0..len]);
    buffer[len] = 0;
    return buffer[0..len :0];
}

/// Where the letter begins that has the byte at `end`. Texts that are not UTF-8 end just there.
fn wholeLetters(text: []const u8, end: usize) usize {
    var letter = end;
    while (letter > 0 and end - letter < 3 and text[letter] & 0xc0 == 0x80) letter -= 1;
    const length = std.unicode.utf8ByteSequenceLength(text[letter]) catch return end;
    return if (letter + length > end) letter else end;
}

test cut {
    var buffer: [6]u8 = undefined;
    try std.testing.expectEqualStrings("abc", cut(&buffer, "abc"));
    try std.testing.expectEqualStrings("defgh", cut(&buffer, "defghi"));
    try std.testing.expectEqualStrings("", cut(buffer[5..], "x"));
    try std.testing.expectEqualStrings("abcd", cut(&buffer, "abcdé"));
    try std.testing.expectEqualStrings("abcé", cut(&buffer, "abcéd"));
    try std.testing.expectEqualStrings("ab", cut(&buffer, "ab\xf0\x9f\x98\x80"));
    try std.testing.expectEqualStrings("a\x80\x80\x80\x80", cut(&buffer, "a\x80\x80\x80\x80\x80"));
    try std.testing.expectEqualStrings("abcd\xe4", cut(&buffer, "abcd\xe4\xf6"));
    try std.testing.expectEqualStrings("", cut(buffer[5..], "é"));
}

pub fn dupe(text: []const u8) [:0]u8 {
    return gpa.dupeSentinel(u8, text, 0) catch oom();
}
