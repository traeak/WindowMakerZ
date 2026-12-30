//! Which monitor windows, icons and the pointer are on, and how much of it windows may
//! use. A monitor is called a head here. If we do not know about any, the whole screen
//! is one.

const common = @import("common.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const freespace = @import("freespace.zig");
const geometry = @import("geometry.zig");
const heads = @import("heads.zig");
const input = @import("x11/input.zig");
const monitors = @import("x11/monitors.zig");
const preferences = @import("preferences.zig");
const screen_zig = @import("screen.zig");
const window_zig = @import("window.zig");
const appicons = @import("appicon.zig");
const cores = @import("x11/window.zig");
const docks = @import("dock.zig");
const Rect = freespace.Rect;

/// What we know about the monitors.
pub const Heads = extern struct {
    /// See known().
    screens: ?[*]geometry.Rect,
    /// 0 if we do not know about any.
    count: c_int,
    primary_head: c_int,
};

/// Empty if we do not know about any.
pub fn known(screen: *const screen_zig.Screen) []const geometry.Rect {
    const count = screen.xine_info.count;
    if (count <= 0) return &.{};
    const all: [*]const geometry.Rect = @ptrCast(@alignCast(screen.xine_info.screens.?));
    return all[0..@intCast(count)];
}

/// Of each head, or of the whole screen: the parts that icons may use, and those that windows
/// may use.
pub const UsableAreas = struct {
    icons: []geometry.Area,
    windows: []geometry.Area,

    /// Null as long as there are none.
    pub fn of(screen: *const screen_zig.Screen) ?UsableAreas {
        const icons: [*]geometry.Area = @ptrCast(@alignCast(screen.usableArea orelse return null));
        const windows: [*]geometry.Area = @ptrCast(@alignCast(screen.totalUsableArea.?));
        const count: usize = @intCast(@max(1, screen.xine_info.count));
        return .{ .icons = icons[0..count], .windows = windows[0..count] };
    }

    /// Takes the list, and uses it for both.
    pub fn set(screen: *screen_zig.Screen, areas: []geometry.Area) void {
        screen.usableArea = @ptrCast(areas.ptr);
        screen.totalUsableArea = @ptrCast((gpa.dupe(geometry.Area, areas) catch common.oom()).ptr);
    }
};

fn rectOfHead(screen: *const screen_zig.Screen, head: c_int) Rect {
    return heads.rectOf(wGetRectForHead(screen, head));
}

pub fn wInitXinerama(screen: *screen_zig.Screen) void {
    screen.xine_info.primary_head = 0;
    screen.xine_info.screens = @ptrCast(monitors.wGetHeads(&screen.xine_info.count));
}

pub fn wXineramaHeads(screen: *const screen_zig.Screen) c_int {
    return if (screen.xine_info.count != 0) screen.xine_info.count else 1;
}

/// The flags of wGetRectPlacementInfo(): the rectangle is on no head, on more than one, or
/// only a part of it is on a head.
pub const is_dead: c_int = 1;
pub const is_on_multiple: c_int = 2;
pub const is_partial: c_int = 4;

/// The head that has most of the rectangle.
pub fn wGetRectPlacementInfo(screen: *screen_zig.Screen, rect: geometry.Rect, flags: *c_int) c_int {
    flags.* = 0;
    const whole = [_]geometry.Rect{.{
        .pos = .{ .x = 0, .y = 0 },
        .size = .{ .width = @intCast(screen.scr_width), .height = @intCast(screen.scr_height) },
    }};
    const several = screen.xine_info.count > 1;
    const cover = heads.cover(if (several) known(screen) else &whole, heads.rectOf(rect));
    if (cover.multiple) flags.* |= is_on_multiple;
    if (cover.partial) flags.* |= is_partial;
    if (cover.best == null) flags.* |= is_dead;
    if (!several) return screen.xine_info.primary_head;
    return if (cover.best) |best| @intCast(best) else wGetHeadForPointerLocation(screen);
}

/// The head that has most of the rectangle, or the one with the pointer if none has.
pub fn wGetHeadForRect(screen: *screen_zig.Screen, rect: geometry.Rect) c_int {
    if (heads.cover(known(screen), heads.rectOf(rect)).best) |best| return @intCast(best);
    return wGetHeadForPointerLocation(screen);
}

pub fn wGetHeadForWindow(window: ?*window_zig.Window) c_int {
    const w = window orelse return 0;
    if (w.frame == null) return 0;
    const core = w.frame.*.core;
    return wGetHeadForRect(w.screen_ptr, .{
        .pos = .{ .x = w.frame_x, .y = w.frame_y },
        .size = .{ .width = @intCast(core.*.width), .height = @intCast(core.*.height) },
    });
}

pub fn wWindowTouchesHead(window: ?*window_zig.Window, head: c_int) c.Bool {
    const w = window orelse return c.False;
    if (w.frame == null) return c.False;
    return touches(w.screen_ptr, w.frame_x, w.frame_y, w.frame.*.core, head);
}

pub fn wAppIconTouchesHead(icon: ?*appicons.AppIcon, head: c_int) c.Bool {
    const i = icon orelse return c.False;
    if (i.icon == null) return c.False;
    const core = i.icon.*.core;
    return touches(core.*.screen_ptr, i.x_pos, i.y_pos, core, head);
}

fn touches(screen: *const screen_zig.Screen, x: c_int, y: c_int, core: *const cores.Core, head: c_int) c.Bool {
    const rect: Rect = .{ .x = x, .y = y, .w = core.width, .h = core.height };
    return @intFromBool(freespace.commonArea(rect, rectOfHead(screen, head)) != 0);
}

/// The next head in that direction, or -1.
pub fn wGetHeadRelativeToCurrentHead(screen: *screen_zig.Screen, current: c_int, direction: heads.Direction) c_int {
    const next = heads.next(known(screen), @intCast(current), rectOfHead(screen, current), direction) orelse return -1;
    return @intCast(next);
}

pub fn wGetHeadForPoint(screen: *screen_zig.Screen, point: geometry.Point) c_int {
    const head = heads.at(known(screen), .{ .x = point.x, .y = point.y }) orelse return screen.xine_info.primary_head;
    return @intCast(head);
}

pub fn wGetHeadForPointerLocation(screen: *screen_zig.Screen) c_int {
    var point: geometry.Point = undefined;
    if (screen.xine_info.count == 0 or input.wQueryPointer(screen, null, &point.x, &point.y, null) == 0) {
        return screen.xine_info.primary_head;
    }
    return wGetHeadForPoint(screen, point);
}

pub fn wGetRectForHead(screen: *const screen_zig.Screen, head: c_int) geometry.Rect {
    const all = known(screen);
    if (head >= 0 and head < all.len) return all[@intCast(head)];
    return .{
        .pos = .{ .x = 0, .y = 0 },
        .size = .{ .width = @intCast(screen.scr_width), .height = @intCast(screen.scr_height) },
    };
}

/// The part of the head that windows may use. `total` gets all of it, if it is not null.
pub fn wGetUsableAreaForHead(screen: *screen_zig.Screen, head: c_int, total: ?*geometry.Area, without_icons: c.Bool) geometry.Area {
    const rect = wGetRectForHead(screen, head);
    const all: geometry.Area = .{
        .x1 = rect.pos.x,
        .y1 = rect.pos.y,
        .x2 = rect.pos.x + cast(c_int, rect.size.width),
        .y2 = rect.pos.y + cast(c_int, rect.size.height),
    };
    if (total) |t| t.* = all;

    var area = all;
    if (head >= 0 and head < @max(1, screen.xine_info.count)) {
        const usable = UsableAreas.of(screen).?;
        area = (if (without_icons != 0) usable.windows else usable.icons)[@intCast(head)];
    }
    if (without_icons == 0 or screen.dock == null) return area;

    const dock: *const docks.Dock = screen.dock;
    const offset = preferences.icon_size + c.DOCK_EXTRA_SPACE;
    if (preferences.no_window_over_dock != 0) {
        if (wAppIconTouchesHead(dock.icon_array[0], head) != 0) {
            if (dock.on_right_side) area.x2 -= offset else area.x1 += offset;
        }
    } else if (preferences.no_window_over_icons != 0 and preferences.icon_yard & preferences.yard.vertical != 0) {
        // The icons are next to the dock if both are on the same side
        const icons_on_right_side = preferences.icon_yard & preferences.yard.right != 0;
        if (dock.on_right_side and icons_on_right_side) area.x2 -= offset;
        if (!dock.on_right_side and !icons_on_right_side) area.x1 += offset;
    }
    return area;
}

pub fn wGetPointToCenterRectInHead(screen: *screen_zig.Screen, head: c_int, width: c_int, height: c_int) geometry.Point {
    const rect = wGetRectForHead(screen, head);
    return .{ .x = center(rect.pos.x, rect.size.width, width), .y = center(rect.pos.y, rect.size.height, height) };
}

/// Something that is larger than the head sticks out on both sides.
fn center(start: c_int, length: c_uint, size: c_int) c_int {
    return start + @divTrunc(cast(c_int, length) - size, 2);
}

/// The smallest rectangle that has both in it.
pub fn wGetRectUnion(a: *const geometry.Rect, b: *const geometry.Rect, result: *geometry.Rect) void {
    const rect = heads.around(heads.rectOf(a.*), heads.rectOf(b.*));
    result.* = .{
        .pos = .{ .x = @intCast(rect.x), .y = @intCast(rect.y) },
        .size = .{ .width = @intCast(rect.w), .height = @intCast(rect.h) },
    };
}
