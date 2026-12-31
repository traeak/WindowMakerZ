//! JPEG files, with libjpeg.

const std = @import("std");
const c = @import("formats_c");
const common = @import("common.zig");
const guard = @import("guard.zig");
const Image = @import("image.zig").Image;
const gpa = common.gpa;

/// What libjpeg does with errors. Usually it ends the program.
const Errors = extern struct {
    manager: c.jpeg_error_mgr,
    jump: c.jmp_buf,

    fn init(errors: *Errors) *c.jpeg_error_mgr {
        const manager: *c.jpeg_error_mgr = c.jpeg_std_error(&errors.manager);
        manager.error_exit = leave;
        if (@import("builtin").is_test) manager.output_message = ignore;
        return manager;
    }

    fn leave(library: c.j_common_ptr) callconv(.c) void {
        const manager: *c.jpeg_error_mgr = library.*.err;
        manager.output_message.?(library);
        const errors: *Errors = @alignCast(@fieldParentPtr("manager", manager));
        c.longjmp(&errors.jump, 1);
    }

    fn ignore(_: c.j_common_ptr) callconv(.c) void {}
};

const Loader = struct {
    file: []const u8,
    library: c.jpeg_decompress_struct,
    image: ?*Image = null,
    out_of_memory: bool = false,

    fn run(loader: *Loader) void {
        const library = &loader.library;
        c.jpeg_CreateDecompress(library, c.JPEG_LIB_VERSION, @sizeOf(c.jpeg_decompress_struct));
        c.jpeg_mem_src(library, loader.file.ptr, @intCast(loader.file.len));
        _ = c.jpeg_read_header(library, 1);

        const image = Image.create(library.image_width, library.image_height, .rgb) catch {
            loader.out_of_memory = true;
            return;
        };
        loader.image = image;
        const gray = library.jpeg_color_space == c.JCS_GRAYSCALE;
        library.out_color_space = if (gray) c.JCS_GRAYSCALE else c.JCS_RGB;
        library.quantize_colors = 0;
        library.do_fancy_upsampling = 0;
        library.do_block_smoothing = 0;
        _ = c.jpeg_start_decompress(library);
        for (0..image.h()) |y| {
            const row = image.row(y);
            // At the end of the row, so that nothing is overwritten before it is needed
            const values = if (gray) row[image.w() * 2 ..] else row;
            var rows = [1]c.JSAMPROW{values.ptr};
            _ = c.jpeg_read_scanlines(library, &rows, 1);
            if (gray) for (0..image.w()) |x| {
                const value = values[x];
                row[x * 3 ..][0..3].* = @splat(value);
            };
        }
        _ = c.jpeg_finish_decompress(library);
    }
};

pub fn load(file: []const u8) error{ OutOfMemory, BadImage }!*Image {
    var errors: Errors = undefined;
    var loader: Loader = .{ .file = file, .library = std.mem.zeroes(c.jpeg_decompress_struct) };
    loader.library.err = errors.init();
    defer c.jpeg_destroy_decompress(&loader.library);
    if (!guard.run(&errors.jump, &loader, Loader.run)) {
        if (loader.image) |image| image.release();
        return error.BadImage;
    }
    if (loader.out_of_memory) return error.OutOfMemory;
    return loader.image.?;
}

const Saver = struct {
    image: *const Image,
    title: ?[*:0]const u8,
    row: []u8,
    library: c.jpeg_compress_struct,
    /// Allocated by libjpeg.
    file: ?[*]u8 = null,
    len: c_ulong = 0,
    has_file: bool = false,

    fn run(saver: *Saver) void {
        const library = &saver.library;
        const image = saver.image;
        c.jpeg_CreateCompress(library, c.JPEG_LIB_VERSION, @sizeOf(c.jpeg_compress_struct));
        c.jpeg_mem_dest(library, &saver.file, &saver.len);
        saver.has_file = true;

        library.image_width = @intCast(image.width);
        library.image_height = @intCast(image.height);
        library.input_components = 3;
        library.in_color_space = c.JCS_RGB;
        c.jpeg_set_defaults(library);
        c.jpeg_set_quality(library, 85, 1);
        c.jpeg_start_compress(library, 1);
        if (saver.title) |title| c.jpeg_write_marker(library, c.JPEG_COM, title, @intCast(std.mem.len(title)));
        for (0..image.h()) |y| {
            convertRow(image, y, saver.row);
            var rows = [1]c.JSAMPROW{saver.row.ptr};
            _ = c.jpeg_write_scanlines(library, &rows, 1);
        }
        c.jpeg_finish_compress(library);
    }
};

/// Returns what would be in the file.
pub fn save(image: *const Image, title: ?[*:0]const u8) error{ OutOfMemory, Library }![]u8 {
    const row = try gpa.alloc(u8, image.w() * 3);
    defer gpa.free(row);

    var errors: Errors = undefined;
    var saver: Saver = .{ .image = image, .title = title, .row = row, .library = std.mem.zeroes(c.jpeg_compress_struct) };
    saver.library.err = errors.init();
    defer c.jpeg_destroy_compress(&saver.library);
    defer c.free(saver.file);
    if (!guard.run(&errors.jump, &saver, Saver.run)) {
        // This tells where the memory is now
        if (saver.has_file) saver.library.dest.*.term_destination.?(&saver.library);
        return error.Library;
    }
    return gpa.dupe(u8, saver.file.?[0..saver.len]);
}

/// There is no transparency in these files: what cannot be seen at all becomes white.
fn convertRow(image: *const Image, y: usize, row: []u8) void {
    if (image.format != .rgba) return @memcpy(row, image.row(y));
    for (0..image.w()) |x| {
        const pixel = image.pixel(x, y);
        row[x * 3 ..][0..3].* = if (pixel[3] == 0) @splat(255) else pixel[0..3].*;
    }
}

test "save and load" {
    const image = try Image.create(20, 10, .rgba);
    defer image.release();
    image.fill(.{ .red = 200, .green = 100, .blue = 50, .alpha = 10 });
    @memset(image.row(9), 0);
    const file = try save(image, "A title");
    defer gpa.free(file);
    try std.testing.expect(std.mem.find(u8, file, "A title") != null);
    const again = try load(file);
    defer again.release();
    try std.testing.expectEqual(20, again.width);
    for (again.pixel(3, 0), [3]u8{ 200, 100, 50 }) |value, wanted| {
        try std.testing.expect(@abs(@as(i32, value) - wanted) < 8);
    }
    try std.testing.expect(again.pixel(3, 9)[2] > 150);

    const empty = try Image.create(0, 0, .rgb);
    defer empty.release();
    try std.testing.expectError(error.Library, save(empty, null));
    try std.testing.expectError(error.BadImage, load(""));
    try std.testing.expectError(error.BadImage, load(file[0..30]));
}
