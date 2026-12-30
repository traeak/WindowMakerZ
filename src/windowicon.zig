//! The icon that a program offers for a window, and where a panel shows it.

const common = @import("common.zig");
const cores = @import("x11/window.zig");
const ewmh = @import("ewmh.zig");
const iconchoice = @import("iconchoice.zig");
const icons = @import("icon.zig");
const miniaturize = @import("miniaturize.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const properties = @import("x11/properties.zig");
const stacking = @import("stacking.zig");
const applications = @import("application.zig");
const windows = @import("window.zig");
const c = common.c;
const cast = common.cast;
const atom = ewmh.atom;

fn wantedSize() c_int {
    const size = preferences.icon_size;
    if (preferences.enforce_icon_margin == 0) return size;
    // Three quarters of it leave room for the title of a miniwindow. It should be a multiple of 4
    return @as(c_int, @trunc(@as(f64, @floatFromInt(size)) * 0.75 + 0.5)) & ~@as(c_int, 3);
}

fn imageOf(icon: iconchoice.Icon) ?*c.RImage {
    const image: *c.RImage = c.RCreateImage(@intCast(icon.width), @intCast(icon.height), c.True) orelse return null;
    for (icon.pixels, 0..) |number, i| {
        const pixel: u32 = @truncate(@as(c_ulong, @bitCast(number)));
        image.data[4 * i ..][0..4].* = .{ @truncate(pixel >> 16), @truncate(pixel >> 8), @truncate(pixel), @truncate(pixel >> 24) };
    }
    return image;
}

fn scaled(size: c_int, factor: f64) c_uint {
    return @intCast(@max(1, @as(c_int, @trunc(factor * @as(f64, @floatFromInt(size))))));
}

fn bestImage(numbers: []const c_long, wanted: c_int) ?*c.RImage {
    const icon = iconchoice.best(numbers, wanted) orelse return null;
    const image = imageOf(icon) orelse return null;
    if (icon.width <= wanted and icon.height <= wanted) return image;
    defer c.RReleaseImage(image);
    const factor = @as(f64, @floatFromInt(wanted)) / @as(f64, @floatFromInt(@max(icon.width, icon.height)));
    return if (icon.width > icon.height)
        c.RScaleImage(image, @bitCast(wanted), scaled(icon.height, factor))
    else
        c.RScaleImage(image, scaled(icon.width, factor), @bitCast(wanted));
}

/// Null if the window has none.
pub fn read(window: c.Window) ?*c.RImage {
    var count: c_int = undefined;
    const numbers = properties.wGetNumbers(window, atom(.wm_icon), c.XA_CARDINAL, 2, &count) orelse return null;
    defer common.free(numbers);
    const image = bestImage(numbers[0..cast(usize, count)], wantedSize()) orelse return null;
    return icons.wIconValidateIconSize(image, preferences.icon_size);
}

pub fn update(window: *windows.Window) void {
    if (window.net_icon_image != null) c.RReleaseImage(window.net_icon_image);
    window.net_icon_image = read(window.client_win);
    if (window.icon != null) icons.wIconUpdate(window.icon);
    const application: *applications.Application = objects.wApplicationOf(window.main_window) orelse return;
    if (application.app_icon != null) icons.wIconUpdate(application.app_icon.*.icon);
}

/// A panel can show the icons of miniaturized windows itself.
pub fn updatePlace(window: *windows.Window) void {
    const flags = &window.flags;
    const was_shown = flags.net_handle_icon;
    // Some panels only have the place, so having one is enough
    const place = properties.wGetNumbers(window.client_win, atom(.wm_icon_geometry), c.XA_CARDINAL, 4, null);
    flags.net_handle_icon = place != null;
    if (place) |numbers| {
        defer common.free(numbers);
        window.icon_x = @truncate(numbers[0]);
        window.icon_y = @truncate(numbers[1]);
        window.icon_w = @truncate(numbers[2]);
        window.icon_h = @truncate(numbers[3]);
    }
    if (!flags.miniaturized or was_shown == flags.net_handle_icon) return;
    if (flags.net_handle_icon) return removeIcon(window);
    flags.miniaturized = false;
    flags.skip_next_animation = true;
    miniaturize.wIconifyWindow(window);
}

fn removeIcon(window: *windows.Window) void {
    const icon: *icons.Icon = window.icon orelse return;
    if (!icon.mapped) return;
    cores.wCoreUnmap(icon.core.?);
    stacking.RemoveFromStackList(icon.core.?);
    icons.wIconDestroy(icon);
    window.icon = null;
}
