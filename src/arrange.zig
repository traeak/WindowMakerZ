//! Puts the icons in rows again.

const common = @import("common.zig");
const slide = @import("slide.zig");
const xinerama = @import("xinerama.zig");
const appicons = @import("appicon.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windows = @import("window.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;

/// The icons of one monitor. They are in rows or columns, as the user likes.
const Yard = struct {
    /// Where the first icon goes, and which way the next ones.
    x: c_int,
    y: c_int,
    step_x: c_int,
    step_y: c_int,
    /// How many of them are in a row.
    length: c_int,
    /// Of the next icon.
    index: c_int = 0,
    row: c_int = 0,

    fn of(screen: *screens.Screen, head: c_int) Yard {
        const size: c_int = preferences.icon_size;
        const style: c_int = preferences.icon_yard;
        var area = xinerama.wGetUsableAreaForHead(screen, head, null, c.False);
        if (screen.dock != null) {
            const offset = size + c.DOCK_EXTRA_SPACE;
            if (screen.dock.*.on_right_side) area.x2 -= offset else area.x1 += offset;
        }
        const is_right = style & preferences.yard.right != 0;
        const is_top = style & preferences.yard.top != 0;
        const length = if (style & preferences.yard.vertical != 0) area.y2 - area.y1 else area.x2 - area.x1;
        return .{
            .x = if (is_right) area.x2 - size else area.x1,
            .y = if (is_top) area.y1 else area.y2 - size,
            .step_x = if (is_right) -size else size,
            .step_y = if (is_top) size else -size,
            .length = @divTrunc(length, size),
        };
    }

    fn next(yard: *Yard) struct { x: c_int, y: c_int } {
        const is_vertical = preferences.icon_yard & preferences.yard.vertical != 0;
        const column, const line = if (is_vertical) .{ yard.row, yard.index } else .{ yard.index, yard.row };
        yard.index += 1;
        if (yard.index >= yard.length) {
            yard.index = 0;
            yard.row += 1;
        }
        return .{ .x = yard.x + column * yard.step_x, .y = yard.y + line * yard.step_y };
    }
};

/// Without `all` those that the user moved stay where they are.
pub fn wArrangeIcons(screen: *screens.Screen, all: c.Bool) void {
    const count = screen.xine_info.count;
    const yards = gpa.alloc(Yard, cast(usize, if (count != 0) count else 1)) catch common.oom();
    defer gpa.free(yards);
    for (yards, 0..) |*yard, head| yard.* = .of(screen, cast(c_int, head));

    // The oldest ones first, so that fewer of them move
    var app_icon: ?*appicons.AppIcon = screen.app_icon_list;
    while (app_icon) |icon| : (app_icon = icon.next orelse break) {}
    while (app_icon) |icon| : (app_icon = icon.prev) {
        if (icon.docked) continue;
        // Where most of the main window is
        const head = xinerama.wGetHeadForWindow(icon.icon.*.owner);
        const place = yards[cast(usize, head)].next();
        if (@hasDecl(c, "USE_ANIMATIONS") and preferences.no_animations == 0 and
            (icon.x_pos != place.x or icon.y_pos != place.y))
        {
            slide.slide_window(icon.icon.*.core.?.window, icon.x_pos, icon.y_pos, place.x, place.y);
        }
        appicons.wAppIconMove(icon, place.x, place.y);
    }

    var miniwindow: ?*windows.Window = screen.focused_window;
    while (miniwindow) |window| : (miniwindow = window.prev orelse break) {}
    while (miniwindow) |window| : (miniwindow = window.next) {
        defer if (all != 0) {
            window.flags.icon_moved = false;
        };
        if (window.icon == null or !window.flags.miniaturized or window.flags.hidden) continue;
        if (window.frame.?.workspace != screen.current_workspace and !common.isOmnipresent(window) and
            preferences.sticky_icons == 0) continue;
        const head = xinerama.wGetHeadForWindow(window);
        if (all == 0 and window.flags.icon_moved) continue;

        const place = yards[cast(usize, head)].next();
        if (window.icon_x != place.x or window.icon_y != place.y) {
            slide.move_window(window.icon.*.core.?.window, window.icon_x, window.icon_y, place.x, place.y);
        }
        window.icon_x = place.x;
        window.icon_y = place.y;
    }
}
