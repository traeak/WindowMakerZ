//! Programs that draw their own title bar may also draw a shadow around it. That is a part of
//! their window, but not of what the user takes for the window. They tell its size with
//! _GTK_FRAME_EXTENTS.

const std = @import("std");
const common = @import("common.zig");
const ewmh = @import("ewmh.zig");
const freespace = @import("freespace.zig");
const maximize = @import("maximize.zig");
const properties = @import("x11/properties.zig");
const windows = @import("window.zig");
const x11_client = @import("x11/client.zig");
const c = common.c;
const Rect = freespace.Rect;

/// Its width at each edge.
pub const Shadow = struct {
    left: c_int = 0,
    right: c_int = 0,
    top: c_int = 0,
    bottom: c_int = 0,

    pub fn width(shadow: Shadow) c_int {
        return shadow.left + shadow.right;
    }

    pub fn height(shadow: Shadow) c_int {
        return shadow.top + shadow.bottom;
    }

    fn isNone(shadow: Shadow) bool {
        return shadow.width() == 0 and shadow.height() == 0;
    }
};

/// None if the window has a frame that one can see, because that is around the shadow.
pub fn of(window: *const windows.Window) Shadow {
    if (window.flags.fullscreen or common.hasTitlebar(window) or common.hasBorder(window) or common.hasResizebar(window)) return .{};
    return window.shadow;
}

/// The frame of the window without the shadow.
pub fn without(window: *const windows.Window, rect: Rect) Rect {
    const shadow = of(window);
    return .{ .x = rect.x + shadow.left, .y = rect.y + shadow.top, .w = @max(1, rect.w - shadow.width()), .h = @max(1, rect.h - shadow.height()) };
}

/// The frame around this visible part.
pub fn with(window: *const windows.Window, rect: Rect) Rect {
    const shadow = of(window);
    return .{ .x = rect.x - shadow.left, .y = rect.y - shadow.top, .w = rect.w + shadow.width(), .h = rect.h + shadow.height() };
}

/// What the user takes for the window. It has to have a frame.
pub fn visiblePart(window: *const windows.Window) Rect {
    const core = window.frame.?.core;
    return without(window, .{ .x = window.frame_x, .y = window.frame_y, .w = core.width, .h = core.height });
}

pub fn read(window: *windows.Window) void {
    window.shadow = .{};
    const numbers = properties.wGetNumbers(window.client_win, ewmh.atom(.gtk_frame_extents), c.XA_CARDINAL, 4, null) orelse return;
    defer common.free(numbers);
    window.shadow = .{ .left = sane(numbers[0]), .right = sane(numbers[1]), .top = sane(numbers[2]), .bottom = sane(numbers[3]) };
}

fn sane(number: c_long) c_int {
    return @intCast(@max(0, @min(number, 200)));
}

/// Programs have none while they are maximized, but they only hear of that afterwards.
pub fn changed(window: *windows.Window) void {
    const old = window.shadow;
    read(window);
    if (std.meta.eql(old, window.shadow)) return;
    passClicks(window);
    maximize.fitToShadow(window);
}

/// Clicks on the shadow are for what is below. The program knows which part it wants, but the
/// frame would get the others.
pub fn passClicks(window: *windows.Window) void {
    if (window.frame == null) return;
    const has_shadow = !of(window).isNone();
    if (!has_shadow and !window.flags.passes_clicks) return;
    window.flags.passes_clicks = has_shadow;
    x11_client.wWindowSetInput(window, has_shadow);
}
