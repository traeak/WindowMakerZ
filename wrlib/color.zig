//! Hue, saturation and value of a color.

const std = @import("std");
const Color = @import("image.zig").Color;

/// RHSVColor in wraster.h
const Hsv = extern struct {
    /// 0 to 359
    hue: c_ushort,
    saturation: u8,
    value: u8,
};

/// Does not change alpha.
export fn RHSVtoRGB(hsv: *const Hsv, rgb: *Color) void {
    const v: u32 = hsv.value;
    const s: u32 = hsv.saturation;
    const hue: u32 = hsv.hue % 360;
    const f = hue % 60;
    const p = v * (255 - s) / 255;
    const q = v * (255 - s * f / 60) / 255;
    const t = v * (255 - s * (60 - f) / 60) / 255;
    const r, const g, const b = switch (hue / 60) {
        0 => .{ v, t, p },
        1 => .{ q, v, p },
        2 => .{ p, v, t },
        3 => .{ p, q, v },
        4 => .{ t, p, v },
        else => .{ v, p, q },
    };
    rgb.red = @intCast(r);
    rgb.green = @intCast(g);
    rgb.blue = @intCast(b);
}

export fn RRGBtoHSV(rgb: *const Color, hsv: *Hsv) void {
    const r: i32 = rgb.red;
    const g: i32 = rgb.green;
    const b: i32 = rgb.blue;
    const max = @max(r, g, b);
    const range = max - @min(r, g, b);
    const saturation = if (max == 0) 0 else @divTrunc(range * 255, max);
    var hue: i32 = 0;
    if (saturation != 0) {
        const rc = @divTrunc((max - r) * 255, range);
        const gc = @divTrunc((max - g) * 255, range);
        const bc = @divTrunc((max - b) * 255, range);
        hue = if (r == max)
            @divTrunc((bc - gc) * 60, 255)
        else if (g == max)
            2 * 60 + @divTrunc((rc - bc) * 60, 255)
        else
            4 * 60 + @divTrunc((gc - rc) * 60, 255);
        if (hue < 0) hue += 360;
    }
    hsv.* = .{ .hue = @intCast(hue), .saturation = @intCast(saturation), .value = @intCast(max) };
}

test "colors survive the way there and back" {
    for ([_][3]u8{ .{ 0, 0, 0 }, .{ 255, 255, 255 }, .{ 255, 0, 0 }, .{ 0, 255, 0 }, .{ 0, 0, 255 }, .{ 255, 255, 0 } }) |c| {
        var hsv: Hsv = undefined;
        var back: Color = .{ .red = 1, .green = 2, .blue = 3, .alpha = 4 };
        RRGBtoHSV(&.{ .red = c[0], .green = c[1], .blue = c[2], .alpha = 0 }, &hsv);
        RHSVtoRGB(&hsv, &back);
        try std.testing.expectEqual(c, back.rgb());
        try std.testing.expectEqual(4, back.alpha);
    }
}
