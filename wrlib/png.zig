//! PNG files, with libpng.

const std = @import("std");
const c = @import("formats_c");
const common = @import("common.zig");
const guard = @import("guard.zig");
const Image = @import("image.zig").Image;
const gpa = common.gpa;

fn jumpOf(png: *c.png_struct) *c.jmp_buf {
    return c.png_set_longjmp_fn(png, c.longjmp, @sizeOf(c.jmp_buf));
}

/// Libpng tells the user what is wrong, except when testing.
const on_error = if (@import("builtin").is_test) &leave else null;

fn leave(png: ?*c.png_struct, _: ?[*]const u8) callconv(.c) void {
    c.png_longjmp(png, 1);
}

const Loader = struct {
    /// What was not read yet.
    file: []const u8,
    screen_gamma: f64,
    png: ?*c.png_struct = null,
    info: ?*c.png_info = null,
    end: ?*c.png_info = null,
    image: ?*Image = null,
    out_of_memory: bool = false,

    fn read(png: ?*c.png_struct, to: ?[*]u8, len: usize) callconv(.c) void {
        const loader: *Loader = @ptrCast(@alignCast(c.png_get_io_ptr(png)));
        if (loader.file.len < len) c.png_error(png, "Read Error");
        @memcpy(to.?[0..len], loader.file[0..len]);
        loader.file = loader.file[len..];
    }

    fn run(loader: *Loader) void {
        const png = loader.png;
        const info = loader.info;
        c.png_set_read_fn(png, loader, read);
        c.png_read_info(png, info);

        const depth = c.png_get_bit_depth(png, info);
        const colors = c.png_get_color_type(png, info);
        const transparent = c.png_get_valid(png, info, c.PNG_INFO_tRNS) != 0;
        const alpha = transparent or colors & c.PNG_COLOR_MASK_ALPHA != 0;
        const image = Image.create(c.png_get_image_width(png, info), c.png_get_image_height(png, info), if (alpha) .rgba else .rgb) catch {
            loader.out_of_memory = true;
            return;
        };
        loader.image = image;

        // All kinds become red, green and blue with 8 bits
        if (colors == c.PNG_COLOR_TYPE_PALETTE or (colors == c.PNG_COLOR_TYPE_GRAY and depth <= 8) or transparent) c.png_set_expand(png);
        if (depth == 16) c.png_set_strip_16(png);
        if (colors == c.PNG_COLOR_TYPE_GRAY or colors == c.PNG_COLOR_TYPE_GRAY_ALPHA) c.png_set_gray_to_rgb(png);
        var file_gamma: f64 = 0.45;
        _ = c.png_get_gAMA(png, info, &file_gamma);
        c.png_set_gamma(png, loader.screen_gamma, file_gamma);
        const passes: usize = @intCast(c.png_set_interlace_handling(png));
        c.png_read_update_info(png, info);
        if (c.png_get_rowbytes(png, info) != image.row(0).len) c.png_error(png, "unexpected size of the rows");

        for (0..passes) |_| {
            for (0..image.h()) |y| c.png_read_row(png, image.row(y).ptr, null);
        }
        c.png_read_end(png, loader.end);
    }
};

/// The gamma is that of the screen.
pub fn load(file: []const u8, screen_gamma: f64) error{ OutOfMemory, Library }!*Image {
    var loader: Loader = .{ .file = file, .screen_gamma = screen_gamma };
    loader.png = c.png_create_read_struct(c.PNG_LIBPNG_VER_STRING, null, on_error, null) orelse return error.OutOfMemory;
    defer c.png_destroy_read_struct(&loader.png, &loader.info, &loader.end);
    loader.info = c.png_create_info_struct(loader.png) orelse return error.OutOfMemory;
    loader.end = c.png_create_info_struct(loader.png) orelse return error.OutOfMemory;

    if (!guard.run(jumpOf(loader.png.?), &loader, Loader.run)) {
        if (loader.image) |image| image.release();
        return error.Library;
    }
    if (loader.out_of_memory) return error.OutOfMemory;
    return loader.image.?;
}

const Saver = struct {
    image: *const Image,
    title: ?[*:0]const u8,
    png: ?*c.png_struct = null,
    info: ?*c.png_info = null,
    file: std.ArrayList(u8) = .empty,

    fn write(png: ?*c.png_struct, from: ?[*]u8, len: usize) callconv(.c) void {
        const saver: *Saver = @ptrCast(@alignCast(c.png_get_io_ptr(png)));
        saver.file.appendSlice(gpa, from.?[0..len]) catch c.png_error(png, "Out of memory");
    }

    fn flush(_: ?*c.png_struct) callconv(.c) void {}

    fn run(saver: *Saver) void {
        const png = saver.png;
        const info = saver.info;
        const image = saver.image;
        c.png_set_write_fn(png, saver, write, flush);
        const colors = if (image.format == .rgba) c.PNG_COLOR_TYPE_RGB_ALPHA else c.PNG_COLOR_TYPE_RGB;
        c.png_set_IHDR(png, info, @intCast(image.width), @intCast(image.height), 8, colors, c.PNG_INTERLACE_NONE, c.PNG_COMPRESSION_TYPE_BASE, c.PNG_FILTER_TYPE_BASE);
        if (saver.title) |title| {
            var text = std.mem.zeroes(c.png_text);
            text.compression = c.PNG_TEXT_COMPRESSION_NONE;
            text.key = @constCast("Title");
            text.text = @constCast(title);
            c.png_set_text(png, info, &text, 1);
        }
        c.png_write_info(png, info);
        for (0..image.h()) |y| c.png_write_row(png, image.row(y).ptr);
        c.png_write_end(png, null);
    }
};

/// Returns what would be in the file.
pub fn save(image: *const Image, title: ?[*:0]const u8) error{ OutOfMemory, Library }![]u8 {
    var saver: Saver = .{ .image = image, .title = title };
    defer saver.file.deinit(gpa);
    saver.png = c.png_create_write_struct(c.PNG_LIBPNG_VER_STRING, null, on_error, null) orelse return error.OutOfMemory;
    defer c.png_destroy_write_struct(&saver.png, &saver.info);
    saver.info = c.png_create_info_struct(saver.png) orelse return error.OutOfMemory;
    if (!guard.run(jumpOf(saver.png.?), &saver, Saver.run)) return error.Library;
    return saver.file.toOwnedSlice(gpa);
}

test "save and load" {
    const testImage = @import("image.zig").testImage;
    for ([_]@import("image.zig").Format{ .rgb, .rgba }) |format| {
        const image = try testImage(13, 7, format);
        defer image.release();
        const file = try save(image, "A title");
        defer gpa.free(file);
        // This gamma leaves the colors alone
        const again = try load(file, 1.0 / 0.45);
        defer again.release();
        try std.testing.expectEqual(format, again.format);
        try std.testing.expectEqual(13, again.width);
        try std.testing.expectEqualSlices(u8, image.bytes(), again.bytes());
    }
}

test "broken files" {
    const image = try @import("image.zig").testImage(40, 40, .rgb);
    defer image.release();
    const file = try save(image, null);
    defer gpa.free(file);
    for ([_]usize{ 0, 8, 20, 50, file.len / 2, file.len - 4 }) |len| {
        try std.testing.expectError(error.Library, load(file[0..len], 2.2));
    }
}
