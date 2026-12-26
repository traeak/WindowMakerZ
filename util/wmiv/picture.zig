//! The pictures as they are shown.

const std = @import("std");
const common = @import("../common.zig");
const orientation = @import("orientation.zig");
const Size = @import("sizes.zig").Size;
const c = common.c;

pub const Image = c.RImage;

pub fn sizeOf(image: *const Image) Size {
    return .{ .width = image.width, .height = image.height };
}

/// Turned as its Exif data tells.
pub fn load(context: *c.RContext, path: [:0]const u8) ?*Image {
    const image: *Image = c.RLoadImage(context, path, 0) orelse return null;
    const turned: ?*Image = switch (orientation.ofFile(path)) {
        2 => c.RFlipImage(image, c.RHorizontalFlip),
        3 => c.RRotateImage(image, 180),
        4 => c.RFlipImage(image, c.RVerticalFlip),
        5 => flipAndTurn(image, 90),
        6 => c.RRotateImage(image, 90),
        7 => flipAndTurn(image, 270),
        8 => c.RRotateImage(image, 270),
        else => null,
    };
    c.RReleaseImage(if (turned != null) image else return image);
    return turned;
}

fn flipAndTurn(image: *Image, angle: f32) ?*Image {
    const flipped: *Image = c.RFlipImage(image, c.RVerticalFlip) orelse return null;
    defer c.RReleaseImage(flipped);
    return c.RRotateImage(flipped, angle);
}

fn gray(level: u8) c.RColor {
    return .{ .red = level, .green = level, .blue = level, .alpha = 1 };
}

/// Fills the transparent parts with a pattern.
pub fn addBackground(image: *Image) void {
    if (image.format != c.RRGBAFormat) return;
    const back: *Image = c.RCreateImage(@intCast(image.width), @intCast(image.height), c.True) orelse return;
    defer c.RReleaseImage(back);
    c.RFillImage(back, &gray(211));
    const side = 8;
    var x: c_int = 0;
    while (x <= image.width) : (x += side) {
        var y: c_int = if (@mod(@divExact(x, side), 2) != 0) side else 0;
        while (y <= image.height) : (y += 2 * side) c.ROperateRectangle(back, c.RAddOperation, x, y, x + side, y + side, &gray(169));
    }
    c.RCombineImagesWithOpaqueness(image, back, 255);
}

/// A red cross, for files that are no pictures.
pub fn cross(size: Size) ?*Image {
    const image: *Image = c.RCreateImage(@intCast(size.width), @intCast(size.height), c.False) orelse return null;
    c.RFillImage(image, &std.mem.zeroes(c.RColor));

    const width: c_int = @trunc(@as(f64, @floatFromInt(size.width)) * 0.6);
    const height: c_int = @trunc(@as(f64, @floatFromInt(size.height)) * 0.6);
    const left = @divTrunc(size.width - width, 2);
    const top = @divTrunc(size.height - height, 2);
    const right = left + width;
    const bottom = top + height;
    const thickness = std.math.clamp(@divTrunc(size.width + size.height, 100), 3, 8);
    const half = @divTrunc(thickness, 2);
    var i = -half;
    while (i <= half) : (i += 1) {
        drawLine(image, left + i, top, right + i, bottom);
        drawLine(image, left, top + i, right, bottom + i);
        drawLine(image, left + i, bottom, right + i, top);
        drawLine(image, left, bottom - i, right, top - i);
    }
    return image;
}

fn drawLine(image: *Image, x0: c_int, y0: c_int, x1: c_int, y1: c_int) void {
    c.ROperateLine(image, c.RAddOperation, x0, y0, x1, y1, &.{ .red = 255, .green = 0, .blue = 0, .alpha = 0 });
}
