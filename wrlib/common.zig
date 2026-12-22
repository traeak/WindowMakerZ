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
    std_colormap_fail = 17,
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
        else => .internal,
    };
}

pub fn failed(why: Error) ?*Image {
    RErrorCode = why;
    return null;
}

extern "c" fn dgettext(domainname: [*:0]const u8, text: [*:0]const u8) [*:0]const u8;

/// The text domain is bound in context.c.
export fn RMessageForError(why: Error) [*:0]const u8 {
    return dgettext("WRaster", switch (why) {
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
        .std_colormap_fail => "failed to create X standard colormap",
        .x_error => "internal X error",
        .internal, _ => "internal error",
    });
}

extern fn RReleaseMagick() void;
extern fn r_destroy_conversion_tables() void;

/// To be called before the program ends.
export fn RShutdown() void {
    if (@hasDecl(config, "USE_MAGICK")) RReleaseMagick();
    @import("files.zig").releaseCache();
    r_destroy_conversion_tables();
}
