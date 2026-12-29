//! Pictures for the buttons in title bars and the marks in menus.

const std = @import("std");
const common = @import("common.zig");
const present = @import("x11/present.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;

const Pixmap = c.WPixmap;

pub fn wPixmapCreateFromXPMData(screen: *c.WScreen, data: [*:null]const ?[*:0]const u8) ?*Pixmap {
    return create(c.RGetImageFromXPMData(screen.rcontext, @ptrCast(@constCast(data))) orelse return null);
}

/// The bits become the alpha channel of a black picture.
pub fn wPixmapCreateFromXBMData(data: [*]const u8, width: c_int, height: c_int) ?*Pixmap {
    const image: *c.RImage = c.RCreateImage(cast(c_uint, width), cast(c_uint, height), c.True) orelse return null;
    const w = cast(usize, width);
    const stride = (w + 7) / 8;
    const pixels: [*][4]u8 = @ptrCast(image.data);
    for (0..cast(usize, height)) |y| for (0..w) |x| {
        const bit = data[y * stride + x / 8] >> @intCast(x % 8) & 1;
        pixels[y * w + x] = .{ 0, 0, 0, if (bit != 0) 255 else 0 };
    };
    return create(image);
}

/// A picture of what a client provides.
pub fn wPixmapCreateFromClient(screen: *c.WScreen, image: c.Pixmap, mask: c.Pixmap) ?*Pixmap {
    if (image == c.None) return null;
    // A bitmap only says where there is something
    const shape = if (mask == c.None and present.wIsBitmap(image) != 0) image else mask;
    const pixmap = create(present.wGrabAll(screen, image, shape) orelse return null);
    pixmap.client_image = image;
    pixmap.client_mask = mask;
    return pixmap;
}

fn create(picture: *c.RImage) *Pixmap {
    const pixmap = gpa.create(Pixmap) catch common.oom();
    pixmap.* = std.mem.zeroInit(Pixmap, .{ .picture = picture, .width = picture.width, .height = picture.height });
    return pixmap;
}

/// A shared picture stays.
pub fn wPixmapDestroy(pixmap: *Pixmap) void {
    if (!pixmap.shared) c.RReleaseImage(pixmap.picture);
    gpa.destroy(pixmap);
}
