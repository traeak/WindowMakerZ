//! All hues around a circle. The saturation gets less towards its middle.

const std = @import("std");
const common = @import("common.zig");
const render = @import("render");
const c = common.c;

extern "c" fn rint(x: f64) f64;

/// To the nearest number, or the even one if two are equally near.
pub fn round(x: f64) i32 {
    return @intFromFloat(rint(x));
}

/// Of the circle.
pub const diameter = 150;
/// With what is around it.
pub const size = diameter + 4;

pub const Point = struct { x: i32, y: i32 };

pub const Wheel = struct {
    /// With the full brightness. What is outside has a channel that is 0.
    colors: [size][size][3]u8,
    /// How bright each value of a channel is now.
    values: [256]u8,

    pub fn init(wheel: *Wheel) void {
        wheel.setBrightness(255);
        for (0..size / 2) |y| for (y..size - y) |x| {
            // From the middle, with two steps for each pixel
            const dx = 2 * @as(i32, @intCast(x)) - size;
            const dy = 2 * @as(i32, @intCast(y)) - size;
            const distance = @sqrt(@as(f64, @floatFromInt(dx * dx + dy * dy)));
            const saturation = round(255.0 * distance / diameter);
            // The other quarters are turned
            const hue: i32 = if (dx == 0) 90 else 360 - angle(dy, dx) - @as(i32, if (dx < 0) 180 else 0);
            const last = size - 1;
            const turned = [4]struct { usize, usize, i32 }{
                .{ x, y, hue },
                .{ y, x, 270 - hue + @as(i32, if (hue > 270) 360 else 0) },
                .{ last - x, last - y, hue - 180 + @as(i32, if (hue < 180) 360 else 0) },
                .{ last - y, last - x, 90 - hue + @as(i32, if (hue > 90) 360 else 0) },
            };
            for (turned) |one| {
                const to_x, const to_y, const to_hue = one;
                var rgb = std.mem.zeroes(c.RColor);
                if (saturation < 256) c.RHSVtoRGB(&.{ .hue = @intCast(to_hue), .saturation = @intCast(saturation), .value = 255 }, &rgb);
                wheel.colors[to_y][to_x] = .{ rgb.red, rgb.green, rgb.blue };
            }
        };
    }

    /// In degrees.
    fn angle(dy: i32, dx: i32) i32 {
        const slope = @as(f64, @floatFromInt(dy)) / @as(f64, @floatFromInt(dx));
        return round(std.math.atan(slope) * (180.0 / std.math.pi));
    }

    pub fn setBrightness(wheel: *Wheel, brightness: u8) void {
        for (&wheel.values, 0..) |*value, i| {
            const double = (i * brightness) >> 7;
            value.* = @intCast((double >> 1) + (double & 1));
        }
    }

    pub fn contains(wheel: *const Wheel, point: Point) bool {
        const range: render.Rect = .{ .x = 2, .y = 2, .w = diameter + 1, .h = diameter + 1 };
        return range.contains(point.x, point.y) and isInside(wheel.at(point));
    }

    fn at(wheel: *const Wheel, point: Point) [3]u8 {
        return wheel.colors[@intCast(point.y)][@intCast(point.x)];
    }

    fn isInside(rgb: [3]u8) bool {
        return std.mem.findScalar(u8, &rgb, 0) == null;
    }

    /// The point has to be inside.
    pub fn colorAt(wheel: *const Wheel, point: Point) render.Color {
        const rgb = wheel.at(point);
        return .{ .red = wheel.values[rgb[0]], .green = wheel.values[rgb[1]], .blue = wheel.values[rgb[2]], .alpha = 255 };
    }

    /// The same with the full brightness.
    pub fn brightestAt(wheel: *const Wheel, point: Point) render.Color {
        const rgb = wheel.at(point);
        return .{ .red = rgb[0], .green = rgb[1], .blue = rgb[2], .alpha = 255 };
    }

    /// Where this one is.
    pub fn find(hue: u16, saturation: u8) Point {
        const degrees: f64 = @floatFromInt(hue);
        const part = @as(f64, @floatFromInt(saturation)) / 255.0;
        const radius = diameter / 2.0;
        return .{
            .x = 2 + round(radius * (1 + part * @cos(degrees * std.math.pi / 180.0))),
            .y = 2 + round(radius * (1 + part * @sin(-degrees * std.math.pi / 180.0))),
        };
    }

    /// The hue in the direction of a point, which can be outside.
    pub fn hueTowards(point: Point) u16 {
        const dx = 2 * point.x - size;
        const dy = 2 * point.y - size;
        if (dx == 0) return if (dy < 0) 90 else 270;
        var hue = angle(-dy, dx);
        if (dx < 0) hue += 180;
        if (dx > 0 and dy > 0) hue += 360;
        return @intCast(hue);
    }

    /// What is outside stays as it is.
    pub fn paint(wheel: *const Wheel, canvas: render.Canvas, place: render.Rect) void {
        for (&wheel.colors, 0..) |*row, y| for (row, 0..) |rgb, x| {
            if (!isInside(rgb)) continue;
            const pixel = [3]u8{ wheel.values[rgb[0]], wheel.values[rgb[1]], wheel.values[rgb[2]] };
            const to_x = place.x + @as(i32, @intCast(x));
            const to_y = place.y + @as(i32, @intCast(y));
            if (canvas.clip.contains(to_x, to_y)) canvas.put(to_x, to_y, pixel, 255);
        };
    }
};
