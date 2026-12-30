//! Colors: from the names that people write into the configuration, and to the pixels
//! that the server wants.

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const main = @import("../main.zig");
const preferences = @import("../preferences.zig");
const screens = @import("../screen.zig");
const c = common.c;

/// The number that X has for a color.
const Pixel = c_ulong;

/// Decides which of the visuals of the screen our windows have, and gives it what
/// images are prepared with. Returns False after a message if that isn't possible.
pub fn wInitColors(screen: *screens.Screen) c.Bool {
    var wanted = std.mem.zeroes(c.RContextAttributes);
    wanted.flags = c.RC_RenderMode;
    wanted.render_mode = if (preferences.no_dithering != 0) c.RBestMatchRendering else c.RDitheredRendering;
    if (main.getWVisualID(screen.screen) >= 0) {
        wanted.flags |= c.RC_VisualID;
        wanted.visualid = @intCast(main.getWVisualID(screen.screen));
    } else {
        // The best one may be one with transparency, which is for compositors
        wanted.flags |= c.RC_DefaultVisual;
    }

    screen.rcontext = c.RCreateContext(display.dpy, screen.screen, &wanted);
    const context = screen.rcontext orelse {
        common.fatal(@src(), common.tr("can't create Context on screen %d, %s"), .{ screen.screen, c.RMessageForError(c.RErrorCode) });
        return c.False;
    };
    screen.w_visual = context.*.visual;
    screen.w_depth = context.*.depth;
    screen.w_colormap = context.*.cmap;
    return c.True;
}

/// What programs get that don't ask for something else.
pub fn wDefaultVisual(id: *c_int, class: *c_int) void {
    const visual: *const c.Visual = c.XDefaultVisual(display.dpy, c.XDefaultScreen(display.dpy));
    id.* = @intCast(visual.visualid);
    class.* = visual.class;
}

/// For the default screen, when nobody manages it.
pub fn defaultContext() ?*c.RContext {
    return c.RCreateContext(display.dpy, c.XDefaultScreen(display.dpy), null);
}

/// For people who want to know what our windows have.
pub fn describe(screen: *const screens.Screen) struct { visual: c_uint, class: [*:0]const u8, depth: c_int } {
    const visual: *const c.Visual = screen.w_visual.?;
    return .{ .visual = @truncate(visual.visualid), .class = "TrueColor", .depth = screen.w_depth };
}

/// The names of the X server, "#rgb" and "rgb:r/g/b" and so on.
pub fn wParseColor(name: [*:0]const u8, color: *c.RColor) c.Bool {
    var found: c.XColor = undefined;
    const map = c.XDefaultColormap(display.dpy, c.XDefaultScreen(display.dpy));
    if (c.XParseColor(display.dpy, map, name, &found) == 0) return c.False;
    color.* = .{
        .red = @truncate(found.red >> 8),
        .green = @truncate(found.green >> 8),
        .blue = @truncate(found.blue >> 8),
        .alpha = 255,
    };
    return c.True;
}

/// What decides which number a color has in a window.
pub const Look = struct {
    visual: *const c.Visual,
    depth: c_int,
    colormap: c.Colormap,

    pub fn of(screen: *const screens.Screen) Look {
        return .{ .visual = screen.w_visual.?, .depth = screen.w_depth, .colormap = screen.w_colormap };
    }

    /// For the borders and backgrounds of windows.
    pub fn pixel(look: Look, color: c.RColor) Pixel {
        return find(look, color).pixel;
    }
};

/// The nearest color that the screen has. Areas in one color would be dithered
/// without this on screens that have only a few.
pub fn wShownColor(screen: *const screens.Screen, color: c.RColor) c.RColor {
    const found = find(.of(screen), color);
    return .{
        .red = @truncate(found.red >> 8),
        .green = @truncate(found.green >> 8),
        .blue = @truncate(found.blue >> 8),
        .alpha = color.alpha,
    };
}

fn find(look: Look, color: c.RColor) c.XColor {
    const visual = look.visual;
    var result = std.mem.zeroes(c.XColor);
    result.red = @as(c_ushort, color.red) * 0x101;
    result.green = @as(c_ushort, color.green) * 0x101;
    result.blue = @as(c_ushort, color.blue) * 0x101;

    const masks = [_]c_ulong{ visual.red_mask, visual.green_mask, visual.blue_mask };
    const has_all = for (masks) |mask| {
        if (@popCount(mask) < 8) break false;
    } else true;
    if (has_all) {
        // What is left is alpha, like the server does it
        if (look.depth == 32) result.pixel = 0xffff_ffff & ~(masks[0] | masks[1] | masks[2]);
        for (masks, [_]u8{ color.red, color.green, color.blue }) |mask, value| {
            // The bits of the mask are next to each other
            const shift = @ctz(mask);
            result.pixel |= @as(c_ulong, value) * (mask >> @intCast(shift)) / 255 << @intCast(shift);
        }
    } else {
        // The server knows the nearest one that it has, and gives us the same again
        // for the same color
        _ = c.XAllocColor(display.dpy, look.colormap, &result);
    }
    return result;
}
