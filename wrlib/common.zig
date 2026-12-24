//! What the files of wrlib share.

const std = @import("std");
const builtin = @import("builtin");
const config = @import("config");
const Image = @import("image.zig").Image;

/// The C code that is left uses malloc() and free() for the same memory.
pub const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

pub const io = std.Io.Threaded.global_single_threaded.io();

/// RERR_... in wraster.h
pub const Error = enum(c_int) {
    none = 0,
    open = 1,
    read = 2,
    write = 3,
    no_memory = 4,
    no_color = 5,
    bad_image_file = 6,
    bad_format = 7,
    bad_index = 8,
    bad_visual_id = 16,
    no_true_color = 17,
    x_error = 127,
    internal = 128,
    _,
};

/// Why the last function returned nothing.
pub export var RErrorCode: Error = .none;

pub fn code(e: anyerror) Error {
    return switch (e) {
        error.OutOfMemory => .no_memory,
        error.Open => .open,
        error.Read => .read,
        error.WriteFailed => .write,
        error.BadImage => .bad_image_file,
        error.BadFormat => .bad_format,
        else => .internal,
    };
}

pub fn failed(why: Error) ?*Image {
    RErrorCode = why;
    return null;
}

extern "c" fn dprintf(fd: c_int, format: [*:0]const u8, ...) c_int;
extern "c" fn bindtextdomain(domainname: [*:0]const u8, directory: [*:0]const u8) ?[*:0]const u8;
extern "c" fn dgettext(domainname: [*:0]const u8, text: [*:0]const u8) [*:0]const u8;

/// Finds the translations when the first one is needed, so that nobody has to
/// initialize the library. It does no harm if two threads do that.
pub export fn r_translate(text: [*:0]const u8) [*:0]const u8 {
    const bound = struct {
        var done: std.atomic.Value(bool) = .init(false);
    };
    if (!bound.done.load(.acquire)) {
        _ = bindtextdomain("WRaster", std.c.getenv("NLSPATH") orelse config.LOCALEDIR);
        bound.done.store(true, .release);
    }
    return dgettext("WRaster", text);
}

/// To standard error, with a format of printf() that gets translated.
pub fn message(format: [*:0]const u8, args: anytype) void {
    _ = @call(.auto, dprintf, .{ std.posix.STDERR_FILENO, r_translate(format) } ++ args);
}

export fn RMessageForError(why: Error) [*:0]const u8 {
    return r_translate(switch (why) {
        .none => "no error",
        .open => "could not open file",
        .read => "error reading from file",
        .write => "error writing to file",
        .no_memory => "out of memory",
        .no_color => "out of color cells",
        .bad_image_file => "invalid or corrupted image file",
        .bad_format => "image format is not supported",
        .bad_index => "file does not contain requested image index",
        .bad_visual_id => "request for an invalid Visual ID",
        .no_true_color => "only TrueColor displays are supported",
        .x_error => "internal X error",
        .internal, _ => "internal error",
    });
}

/// To be called before the program ends.
export fn RShutdown() void {
    @import("files.zig").releaseCache();
}
