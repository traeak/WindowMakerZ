//! Pictures to choose colors from. Those of the user are files in a directory.

const std = @import("std");
const common = @import("common.zig");
const render = @import("render");
const textures = @import("textures.zig");
const Point = @import("colorwheel.zig").Point;
const round = @import("colorwheel.zig").round;
const c = common.c;
const gpa = common.gpa;
const io = std.Io.Threaded.global_single_threaded.io();

pub const Palette = struct {
    image: *render.Image,
    /// As it is shown.
    scaled: *render.Image,

    pub const w = 182;
    pub const h = 106;

    /// Takes the image.
    pub fn init(image: *render.Image) Palette {
        return .{ .image = image, .scaled = textures.made(c.RScaleImage(@ptrCast(image), w, h)) };
    }

    pub fn deinit(palette: Palette) void {
        palette.image.release();
        palette.scaled.release();
    }

    /// Null if it is not a picture.
    pub fn load(context: *c.RContext, path: [:0]const u8) ?Palette {
        const image = c.RLoadImage(context, path, 0) orelse return null;
        return .init(@ptrCast(image));
    }

    /// The hues from the top to the bottom, from white to black.
    pub fn spectrum() error{OutOfMemory}!Palette {
        const image = try render.Image.create(511, 360, .rgb);
        for (0..image.h()) |y| for (0..image.w()) |x| {
            var rgb: c.RColor = undefined;
            c.RHSVtoRGB(&.{ .hue = @intCast(y), .saturation = @intCast(@min(x, 255)), .value = @intCast(255 - (x -| 256)) }, &rgb);
            image.pixel(x, y)[0..3].* = .{ rgb.red, rgb.green, rgb.blue };
        };
        return .init(image);
    }

    pub fn contains(point: Point) bool {
        const range: render.Rect = .{ .x = 2, .y = 2, .w = w - 4, .h = h - 4 };
        return range.contains(point.x, point.y);
    }

    /// The nearest one that can be chosen, for a point outside.
    pub fn nearest(point: Point) Point {
        return .{
            .x = if (point.x >= w) w - 2 else @max(2, point.x),
            .y = if (point.y >= h) h - 2 else @max(2, point.y),
        };
    }

    pub fn colorAt(palette: Palette, point: Point) render.Color {
        const pixel = palette.image.pixel(whole(point.x, palette.image.width, w), whole(point.y, palette.image.height, h));
        return .{ .red = pixel[0], .green = pixel[1], .blue = pixel[2], .alpha = 255 };
    }

    /// From the picture as it is shown to that of the file.
    fn whole(place: i32, length: i32, shown: i32) usize {
        const ratio = @as(f64, @floatFromInt(length)) / @as(f64, @floatFromInt(shown));
        return @intCast(@min(round(@as(f64, @floatFromInt(place)) * ratio), length - 1));
    }
};

/// A name that is like this one, with the next number at its end. The caller has to free it.
pub fn nextName(name: []const u8) error{OutOfMemory}![:0]u8 {
    const start = std.mem.findScalarLast(u8, name, '{');
    const number: ?i32 = if (start) |at| numberIn(name[at..]) else null;
    if (number == null) return std.mem.concatWithSentinel(gpa, u8, &.{ name, " {1}" }, 0);
    // Without the space
    return std.fmt.allocPrintSentinel(gpa, "{s} {{{d}}}", .{ name[0..start.? -| 1], number.? +| 1 }, 0);
}

/// Of something like "{1}".
fn numberIn(text: []const u8) ?i32 {
    if (text.len < 3 or text[text.len - 1] != '}') return null;
    return std.fmt.parseInt(i32, text[1 .. text.len - 1], 10) catch null;
}

/// The names of all files that are not hidden. The caller has to free them, with the arena.
pub fn list(arena: std.mem.Allocator, path: []const u8) error{ OutOfMemory, Unreadable }![][]const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    const directory = std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch return error.Unreadable;
    defer directory.close(io);
    var iterator = directory.iterate();
    while (iterator.next(io) catch null) |entry| {
        if (entry.name[0] != '.') try names.append(arena, try arena.dupe(u8, entry.name));
    }
    return names.items;
}
