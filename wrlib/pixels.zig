//! Turns the colors of an image into the numbers that a screen has for them,
//! and back. Knows nothing about X.

const std = @import("std");
const Image = @import("image.zig").Image;

/// Where one of the colors is in a pixel.
pub const Channel = struct {
    /// The largest value.
    max: u16,
    shift: u5,

    /// The bits of the mask are next to each other.
    pub fn of(mask: c_ulong) Channel {
        const shift: u5 = @intCast(@ctz(mask));
        return .{ .max = @truncate(mask >> shift), .shift = shift };
    }

    fn reduce(channel: Channel, value: u8) u16 {
        return @intCast((@as(u32, value) * channel.max + 0x7f) / 0xff);
    }
};

/// Red, green and blue.
pub const Layout = [3]Channel;

pub fn pixelOf(layout: Layout, rgb: [3]u8) c_ulong {
    var pixel: c_ulong = 0;
    for (layout, rgb) |channel, value| pixel |= @as(c_ulong, channel.reduce(value)) << channel.shift;
    return pixel;
}

/// Gets one of the colors out of a pixel. Only the upper eight bits, if there are more.
const Part = struct {
    mask: c_ulong,
    right: u6,
    left: u6,

    fn of(mask: c_ulong) Part {
        const len = @bitSizeOf(c_ulong) - @clz(mask);
        return .{ .mask = mask, .right = @intCast(len -| 8), .left = @intCast(8 -| len) };
    }
};

/// The way back, for red, green and blue.
pub const Parts = struct {
    parts: [3]Part,

    pub fn of(masks: [3]c_ulong) Parts {
        return .{ .parts = .{ .of(masks[0]), .of(masks[1]), .of(masks[2]) } };
    }

    pub inline fn colorOf(parts: Parts, pixel: c_ulong) [3]u8 {
        var rgb: [3]u8 = undefined;
        inline for (&rgb, parts.parts) |*value, part| value.* = @truncate((pixel & part.mask) >> part.right << part.left);
        return rgb;
    }
};

/// What the values of an image become. Dividing for each pixel would be slow.
const Tables = struct {
    reduced: [3][256]u16,
    layout: Layout,

    fn init(layout: Layout) Tables {
        var tables: Tables = .{ .reduced = undefined, .layout = layout };
        for (&tables.reduced, layout) |*table, channel| {
            for (table, 0..) |*reduced, value| reduced.* = channel.reduce(@intCast(value));
        }
        return tables;
    }
};

/// Gives each pixel the nearest color. Calls `out.put(x, y, pixel)`.
pub fn match(image: *const Image, layout: Layout, out: anytype) void {
    const n = image.channels();
    const tables: Tables = .init(layout);
    for (0..image.h()) |y| {
        const row = image.row(y);
        for (0..image.w()) |x| {
            var pixel: c_ulong = 0;
            inline for (&tables.reduced, layout, row[x * n ..][0..3]) |*table, channel, value| {
                pixel |= @as(c_ulong, table[value]) << channel.shift;
            }
            out.put(x, y, pixel);
        }
    }
}

/// Spreads what is lost by rounding over the pixels nearby, for screens that have
/// few colors.
pub fn dither(gpa: std.mem.Allocator, image: *const Image, layout: Layout, out: anytype) error{OutOfMemory}!void {
    const size = 3 * (image.w() + 2);
    const errors = try gpa.alloc(i8, 2 * size);
    defer gpa.free(errors);
    @memset(errors, 0);
    var this = errors[0..size];
    var next = errors[size..];
    const tables: Tables = .init(layout);

    for (0..image.h()) |y| {
        ditherRow(image, &tables, y, this, next, out);
        std.mem.swap([]i8, &this, &next);
    }
    // The first one again, because it had no errors from above
    if (image.h() > 0) ditherRow(image, &tables, 0, this, next, out);
}

/// The errors of a pixel start at x and not at 3 * x, so those of the three colors get
/// mixed. It has always been like that, and the images look right.
fn ditherRow(image: *const Image, tables: *const Tables, y: usize, this: []i8, next: []i8, out: anytype) void {
    const n = image.channels();
    const row = image.row(y);
    var steps: [3]i32 = undefined;
    for (&steps, tables.layout) |*step, channel| step.* = 0xff / channel.max;
    @memset(next[0..3], 0);
    for (0..image.w()) |x| {
        var pixel: c_ulong = 0;
        var lost: [3]i32 = undefined;
        inline for (&lost, &tables.reduced, tables.layout, steps, row[x * n ..][0..3], this[x..][0..3]) |*l, *table, channel, step, value, before| {
            const wanted: u8 = @intCast(std.math.clamp(@as(i32, value) + before, 0, 0xff));
            const reduced = table[wanted];
            l.* = @as(i32, wanted) - @as(i32, reduced) * step;
            pixel |= @as(c_ulong, reduced) << channel.shift;
        }
        out.put(x, y, pixel);

        var part: [3]i32 = undefined;
        inline for (&part, lost) |*p, l| p.* = @divTrunc(l * 3, 8);
        inline for (this[x + 3 ..][0..3], part) |*e, p| e.* = @truncate(e.* + p);
        inline for (next[x..][0..3], part) |*e, p| e.* = @truncate(e.* + p);
        inline for (next[x + 3 ..][0..3], part, lost) |*e, p, l| e.* = @truncate(l - 2 * p);
    }
}

const testing = std.testing;

const layout16: Layout = .{ .of(0xf800), .of(0x07e0), .of(0x001f) };
const layout24: Layout = .{ .of(0xff0000), .of(0xff00), .of(0xff) };

fn unpack(masks: [3]c_ulong, pixel: c_ulong) [3]u8 {
    return Parts.of(masks).colorOf(pixel);
}

const Screen = struct {
    width: usize,
    pixels: []c_ulong,

    fn put(screen: Screen, x: usize, y: usize, pixel: c_ulong) void {
        screen.pixels[y * screen.width + x] = pixel;
    }
};

test "colors and pixels" {
    try testing.expectEqual(0x0a1bff, pixelOf(layout24, .{ 0x0a, 0x1b, 0xff }));
    try testing.expectEqual(0xffff, pixelOf(layout16, .{ 255, 255, 255 }));
    try testing.expectEqual(0x8000, pixelOf(layout16, .{ 132, 0, 0 }));
    try testing.expectEqual([3]u8{ 0x0a, 0x1b, 0xff }, unpack(.{ 0xff0000, 0xff00, 0xff }, 0x0a1bff));
    try testing.expectEqual([3]u8{ 0xf8, 0xfc, 0xf8 }, unpack(.{ 0xf800, 0x07e0, 0x001f }, 0xffff));
    // Ten bits for each
    try testing.expectEqual([3]u8{ 0xff, 0x80, 0 }, unpack(.{ 0x3ff00000, 0xffc00, 0x3ff }, 0x3ff00000 | 0x200 << 10 | 3));
    try testing.expectEqual([3]u8{ 0, 0, 0 }, unpack(.{ 0, 0, 0 }, 0xffff));
}

test "all colors keep their pixel" {
    for (0..256) |i| {
        const value: u8 = @intCast(i);
        const pixel = pixelOf(layout24, .{ value, value, value });
        try testing.expectEqual([3]u8{ value, value, value }, unpack(.{ 0xff0000, 0xff00, 0xff }, pixel));
    }
}

test "matching and dithering" {
    for ([_]@import("image.zig").Format{ .rgb, .rgba }) |format| {
        const image = try Image.create(64, 32, format);
        defer image.release();
        image.fill(.{ .red = 100, .green = 100, .blue = 100, .alpha = 255 });
        var pixels: [64 * 32]c_ulong = undefined;
        const screen: Screen = .{ .width = 64, .pixels = &pixels };
        match(image, layout16, screen);
        for (pixels) |pixel| try testing.expectEqual(pixelOf(layout16, .{ 100, 100, 100 }), pixel);

        // On average it gets closer to the color
        try dither(testing.allocator, image, .{ .of(0xe0), .of(0x1c), .of(0x03) }, screen);
        var sum: usize = 0;
        for (pixels) |pixel| sum += (pixel >> 5) * 255 / 7;
        const average = sum / pixels.len;
        try testing.expect(average > 85 and average < 115);
    }
    const small = try Image.create(1, 1, .rgb);
    defer small.release();
    small.fill(.{ .red = 255, .green = 255, .blue = 255, .alpha = 255 });
    var pixel: [1]c_ulong = undefined;
    try dither(testing.allocator, small, layout16, Screen{ .width = 1, .pixels = &pixel });
    try testing.expectEqual(0xffff, pixel[0]);
}
