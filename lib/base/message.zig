//! What the programs have to say goes to stderr and to the system log.

const std = @import("std");
const cast = @import("cast").cast;
const common = @import("common.zig");

/// argv[0]
pub var program: ?[*:0]const u8 = null;

/// The numbers are WMESSAGE_TYPE_* for C.
pub const Kind = enum(c_int) { message, warning, @"error", fatal, _ };

const LOG_PID = 0x01;
const LOG_DAEMON = 3 << 3;
extern "c" fn openlog(name: [*:0]const u8, options: c_int, facility: c_int) void;
var log_is_open = false;

// C passes a va_list as a pointer if its type is an array, and also if it is
// too large for the registers.
extern "c" fn vsnprintf(buffer: [*]u8, size: usize, format: [*:0]const u8, args: *std.builtin.VaList) c_int;

/// Formats like vsnprintf(), and returns if everything fits.
pub fn formatC(w: *std.Io.Writer, format: [*:0]const u8, args: *std.builtin.VaList) bool {
    const rest = w.unusedCapacitySlice();
    if (rest.len == 0) return false;
    const length = cast(usize, @max(vsnprintf(rest.ptr, rest.len, format, args), 0));
    w.advance(@min(length, rest.len - 1));
    return length < rest.len;
}

/// "program(function(file:line)): kind: message"
pub fn send(function: [*:0]const u8, file: [*:0]const u8, line: c_int, kind: Kind, format: [*:0]const u8, ...) callconv(.c) void {
    var args = @cVaStart();
    defer @cVaEnd(&args);
    const name = program orelse "WINGs";
    const prefix, const priority: c_int = switch (kind) {
        .fatal => .{ common.tr("fatal: "), 2 },
        .@"error" => .{ common.tr("error: "), 3 },
        .warning => .{ common.tr("warning: "), 4 },
        .message, _ => .{ "", 6 },
    };

    const cut = "*** message truncated ***";
    var buffer: [2048 + cut.len + 2]u8 = undefined;
    var w: std.Io.Writer = .fixed(buffer[0..2048]);
    w.print("{s}({s}({s}:{d})): {s}", .{ name, function, file, line, prefix }) catch {};
    const whole = formatC(&w, format, &args);
    w.buffer = &buffer;

    // The log adds the name of the program itself
    buffer[w.end] = 0;
    if (!log_is_open) openlog(name, LOG_PID, LOG_DAEMON);
    log_is_open = true;
    const start = @min(std.mem.len(name), w.end);
    std.c.syslog(priority, "%s", buffer[start..].ptr);

    w.print("{s}\n", .{if (whole) "" else cut}) catch {};
    std.Io.File.stderr().writeStreamingAll(common.io, w.buffered()) catch {};
}
