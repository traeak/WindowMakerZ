//! Copying and combining images.

const std = @import("std");
const common = @import("common.zig");
const shared = @import("image");
pub const Color = shared.Color;
pub const Format = shared.Format;
pub const Image = shared.Image;
pub const blend = shared.blend;
pub const testImage = shared.testImage;
const Area = shared.Area;
const combine = shared.combine;

fn clampOpacity(opacity: c_int) u8 {
    return @intCast(std.math.clamp(opacity, 0, 255));
}

export fn RCreateImage(width: c_uint, height: c_uint, alpha: c_int) ?*Image {
    return Image.create(width, height, if (alpha != 0) .rgba else .rgb) catch common.failed(.no_memory);
}

export fn RRetainImage(image: ?*Image) ?*Image {
    if (image) |i| i.ref_count += 1;
    return image;
}

export fn RReleaseImage(image: ?*Image) void {
    if (image) |i| i.release();
}

pub export fn RCloneImage(image: *const Image) ?*Image {
    return image.clone() catch common.failed(.no_memory);
}

/// Returns 0 if there is no such pixel.
export fn RGetPixel(image: *const Image, x: c_int, y: c_int, color: *Color) c_int {
    if (x < 0 or x >= image.width or y < 0 or y >= image.height) return 0;
    const pixel = image.pixel(@intCast(x), @intCast(y));
    color.* = .{ .red = pixel[0], .green = pixel[1], .blue = pixel[2], .alpha = if (pixel.len == 4) pixel[3] else 255 };
    return 1;
}

/// It is smaller than asked for if the image ends before.
export fn RGetSubImage(image: *const Image, x: c_int, y: c_int, width: c_uint, height: c_uint) ?*Image {
    if (x < 0 or y < 0 or x >= image.width or y >= image.height) return common.failed(.internal);
    const left: usize = @intCast(x);
    const top: usize = @intCast(y);
    const new = Image.create(@min(width, image.w() - left), @min(height, image.h() - top), image.format) catch
        return common.failed(.no_memory);
    const start = left * image.channels();
    for (0..new.h()) |i| {
        const to = new.row(i);
        @memcpy(to, image.row(top + i)[start..][0..to.len]);
    }
    return new;
}

/// Puts an image of the same size on another one.
export fn RCombineImagesWithOpaqueness(image: *Image, source: *const Image, opacity: c_int) void {
    const area = Area.clip(image, source, 0, 0, @bitCast(source.width), @bitCast(source.height), 0, 0) orelse return;
    combine(image, source, area, clampOpacity(opacity));
}

pub export fn RCombineArea(image: *Image, source: *const Image, sx: c_int, sy: c_int, width: c_uint, height: c_uint, dx: c_int, dy: c_int) void {
    combine(image, source, Area.clip(image, source, sx, sy, width, height, dx, dy) orelse return, null);
}

export fn RCombineAreaWithOpaqueness(image: *Image, source: *const Image, sx: c_int, sy: c_int, width: c_uint, height: c_uint, dx: c_int, dy: c_int, opacity: c_int) void {
    combine(image, source, Area.clip(image, source, sx, sy, width, height, dx, dy) orelse return, clampOpacity(opacity));
}

/// Copies the colors, and also the alpha channel if both have one. Otherwise
/// the one of the image stays as it is.
export fn RCopyArea(image: *Image, source: *const Image, sx: c_int, sy: c_int, width: c_uint, height: c_uint, dx: c_int, dy: c_int) void {
    const area = Area.clip(image, source, sx, sy, width, height, dx, dy) orelse return;
    const dc = image.channels();
    const sc = source.channels();
    const n = @min(dc, sc);
    for (0..area.height) |y| {
        const to = image.row(area.y + y)[area.x * dc ..][0 .. area.width * dc];
        const from = source.row(area.source_y + y)[area.source_x * sc ..][0 .. area.width * sc];
        if (dc == sc) {
            @memcpy(to, from);
        } else for (0..area.width) |x| @memcpy(to[x * dc ..][0..n], from[x * sc ..][0..n]);
    }
}

/// Fills the transparent parts. The alpha channel stays as it is.
export fn RCombineImageWithColor(image: *Image, color: *const Color) void {
    if (image.format != .rgba) return;
    var i: usize = 0;
    const all = image.bytes();
    while (i < all.len) : (i += 4) {
        const alpha: u32 = all[i + 3];
        for (all[i..][0..3], color.rgb()) |*b, c| b.* = blend(c, b.*, alpha);
    }
}

export fn RMakeTiledImage(tile: *const Image, width: c_uint, height: c_uint) ?*Image {
    const image = Image.create(width, height, tile.format) catch return common.failed(.no_memory);
    if (tile.width == 0 or tile.height == 0) return image;
    for (0..image.h()) |y| {
        const from = tile.row(y % tile.h());
        var to = image.row(y);
        while (to.len > 0) {
            const n = @min(to.len, from.len);
            @memcpy(to[0..n], from[0..n]);
            to = to[n..];
        }
    }
    return image;
}

/// The color is for the parts that the image does not cover.
export fn RMakeCenteredImage(image: *const Image, width: c_uint, height: c_uint, color: *const Color) ?*Image {
    const new = Image.create(width, height, image.format) catch return common.failed(.no_memory);
    RFillImage(new, color);
    const x = center(image.width, new.width);
    const y = center(image.height, new.height);
    RCombineArea(new, image, x[0], y[0], @bitCast(image.width), @bitCast(image.height), x[1], y[1]);
    return new;
}

/// Where to start in the image and in the new one.
fn center(len: c_int, new_len: c_int) [2]c_int {
    return if (len < new_len) .{ 0, @divTrunc(new_len - len, 2) } else .{ @divTrunc(len - new_len, 2), 0 };
}

pub export fn RFillImage(image: *Image, color: *const Color) void {
    image.fill(color.*);
}

/// Like RFillImage(), but a color that is transparent is mixed with what is
/// there. The alpha channel stays as it is then.
export fn RClearImage(image: *Image, color: *const Color) void {
    if (color.alpha == 255) return RFillImage(image, color);
    var i: usize = 0;
    const all = image.bytes();
    while (i < all.len) : (i += image.channels()) {
        for (all[i..][0..3], color.rgb()) |*b, c| b.* = blend(b.*, c, color.alpha);
    }
}

/// The alpha of the color says how bright: 128 does not change it. The color
/// itself is added, but only 1/128 of it.
export fn RLightImage(image: *Image, color: *const Color) void {
    switch (image.channels()) {
        inline 3, 4 => |n| for (@as([][n]u8, @ptrCast(image.bytes()))) |*pixel| {
            for (pixel[0..3], color.rgb()) |*b, c| b.* = @intCast(@min(255, (@as(u32, b.*) * color.alpha + c) / 128));
        },
        else => unreachable,
    }
}

const testing = std.testing;

test "areas are clipped to both images" {
    for ([_]Format{ .rgb, .rgba }) |df| for ([_]Format{ .rgb, .rgba }) |sf| {
        for (1..5) |sw| for (1..5) |dw| {
            const source = try testImage(sw, dw, sf);
            defer source.release();
            const dest = try testImage(dw, sw, df);
            defer dest.release();
            var d: c_int = -6;
            while (d <= 6) : (d += 1) {
                var s: c_int = -6;
                while (s <= 6) : (s += 1) {
                    RCombineArea(dest, source, s, 0, 5, 5, d, -d);
                    RCombineAreaWithOpaqueness(dest, source, 0, s, 9, 2, d, d, 100);
                    RCopyArea(dest, source, s, s, 3, 9, d, 1);
                    RCopyArea(dest, source, 0, 0, @bitCast(@as(c_int, -3)), 9, d, 1);
                }
            }
            RCombineImagesWithOpaqueness(dest, source, 1000);
        };
    };
}

test "copying drops the alpha channel" {
    const source = try testImage(3, 3, .rgba);
    defer source.release();
    const dest = try Image.create(3, 3, .rgb);
    defer dest.release();
    RCopyArea(dest, source, 0, 0, 3, 3, 0, 0);
    for (0..3) |y| for (0..3) |x| try testing.expectEqualSlices(u8, source.pixel(x, y)[0..3], dest.pixel(x, y));
}

test "a source area that starts outside of the destination" {
    const source = try testImage(8, 1, .rgb);
    defer source.release();
    const dest = try Image.create(4, 1, .rgb);
    defer dest.release();
    RFillImage(dest, &.{ .red = 1, .green = 1, .blue = 1, .alpha = 255 });
    RCopyArea(dest, source, 2, 0, 4, 1, -1, 0);
    try testing.expectEqualSlices(u8, source.pixel(3, 0), dest.pixel(0, 0));
    try testing.expectEqualSlices(u8, &.{ 1, 1, 1 }, dest.pixel(3, 0));
}

test "sizes that make no sense" {
    try testing.expectEqual(null, RCreateImage(@bitCast(@as(c_int, -1)), 5, 0));
    const image = RCreateImage(0, 5, 1).?;
    defer image.release();
    RFillImage(image, &.{ .red = 1, .green = 1, .blue = 1, .alpha = 255 });
    const tiled = RMakeTiledImage(image, 3, 3).?;
    tiled.release();
    const centered = RMakeCenteredImage(image, 3, 0, &.{ .red = 1, .green = 1, .blue = 1, .alpha = 255 }).?;
    centered.release();
    try testing.expectEqual(null, RGetSubImage(image, 0, 0, 1, 1));
}
