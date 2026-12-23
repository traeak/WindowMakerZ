//! Colors: from the names that people write into the configuration, and to the pixels
//! that the server wants.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;

/// The names of the X server, "#rgb" and "rgb:r/g/b" and so on.
export fn wParseColor(name: [*:0]const u8, color: *c.RColor) c.Bool {
    var found: c.XColor = undefined;
    const map = c.XDefaultColormap(c.dpy, c.XDefaultScreen(c.dpy));
    if (c.XParseColor(c.dpy, map, name, &found) == 0) return c.False;
    color.* = .{
        .red = @truncate(found.red >> 8),
        .green = @truncate(found.green >> 8),
        .blue = @truncate(found.blue >> 8),
        .alpha = 255,
    };
    return c.True;
}

/// For the borders and backgrounds of windows.
export fn wPixelOf(screen: *const c.WScreen, color: c.RColor) c.WMPixel {
    return find(screen, color).pixel;
}

/// The nearest color that the screen has. Areas in one color would be dithered
/// without this on screens that have only a few.
export fn wShownColor(screen: *const c.WScreen, color: c.RColor) c.RColor {
    const found = find(screen, color);
    return .{
        .red = @truncate(found.red >> 8),
        .green = @truncate(found.green >> 8),
        .blue = @truncate(found.blue >> 8),
        .alpha = color.alpha,
    };
}

fn find(screen: *const c.WScreen, color: c.RColor) c.XColor {
    const visual: *const c.Visual = screen.w_visual;
    var result = std.mem.zeroes(c.XColor);
    result.red = @as(c_ushort, color.red) * 0x101;
    result.green = @as(c_ushort, color.green) * 0x101;
    result.blue = @as(c_ushort, color.blue) * 0x101;

    const masks = [_]c_ulong{ visual.red_mask, visual.green_mask, visual.blue_mask };
    const has_all = visual.class == c.TrueColor and for (masks) |mask| {
        if (@popCount(mask) < 8) break false;
    } else true;
    if (has_all) {
        for (masks, [_]u8{ color.red, color.green, color.blue }) |mask, value| {
            // The bits of the mask are next to each other
            const shift = @ctz(mask);
            result.pixel |= @as(c_ulong, value) * (mask >> @intCast(shift)) / 255 << @intCast(shift);
        }
    } else {
        // The server knows the nearest one that it has, and gives us the same again
        // for the same color
        _ = c.XAllocColor(c.dpy, screen.w_colormap, &result);
    }
    return result;
}
