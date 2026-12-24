//! Which monitor windows, icons and the pointer are on, and how much of it windows may
//! use. A monitor is called a head here. If we do not know about any, the whole screen
//! is one.

const common = @import("common.zig");
const c = common.c;
const cast = common.cast;
const freespace = @import("freespace.zig");
const heads = @import("heads.zig");
const Rect = freespace.Rect;

fn known(screen: *const c.WScreen) []const c.WMRect {
    const count = screen.xine_info.count;
    return if (count > 0) screen.xine_info.screens[0..@intCast(count)] else &.{};
}

fn rectOfHead(screen: *const c.WScreen, head: c_int) Rect {
    return heads.rectOf(wGetRectForHead(screen, head));
}

export fn wInitXinerama(screen: *c.WScreen) void {
    screen.xine_info.primary_head = 0;
    screen.xine_info.screens = c.wGetHeads(&screen.xine_info.count);
}

/// The head that has most of the rectangle. The flags are XFLAG_...
export fn wGetRectPlacementInfo(screen: *c.WScreen, rect: c.WMRect, flags: *c_int) c_int {
    flags.* = c.XFLAG_NONE;
    const whole = [_]c.WMRect{.{
        .pos = .{ .x = 0, .y = 0 },
        .size = .{ .width = @intCast(screen.scr_width), .height = @intCast(screen.scr_height) },
    }};
    const several = screen.xine_info.count > 1;
    const cover = heads.cover(if (several) known(screen) else &whole, heads.rectOf(rect));
    if (cover.multiple) flags.* |= c.XFLAG_MULTIPLE;
    if (cover.partial) flags.* |= c.XFLAG_PARTIAL;
    if (cover.best == null) flags.* |= c.XFLAG_DEAD;
    if (!several) return screen.xine_info.primary_head;
    return if (cover.best) |best| @intCast(best) else wGetHeadForPointerLocation(screen);
}

/// The head that has most of the rectangle, or the one with the pointer if none has.
export fn wGetHeadForRect(screen: *c.WScreen, rect: c.WMRect) c_int {
    if (heads.cover(known(screen), heads.rectOf(rect)).best) |best| return @intCast(best);
    return wGetHeadForPointerLocation(screen);
}

export fn wGetHeadForWindow(window: ?*c.WWindow) c_int {
    const w = window orelse return 0;
    if (w.frame == null) return 0;
    const core = w.frame.*.core;
    return wGetHeadForRect(w.screen_ptr, .{
        .pos = .{ .x = w.frame_x, .y = w.frame_y },
        .size = .{ .width = @intCast(core.*.width), .height = @intCast(core.*.height) },
    });
}

export fn wWindowTouchesHead(window: ?*c.WWindow, head: c_int) c.Bool {
    const w = window orelse return c.False;
    if (w.frame == null) return c.False;
    return touches(w.screen_ptr, w.frame_x, w.frame_y, w.frame.*.core, head);
}

export fn wAppIconTouchesHead(icon: ?*c.WAppIcon, head: c_int) c.Bool {
    const i = icon orelse return c.False;
    if (i.icon == null) return c.False;
    const core = i.icon.*.core;
    return touches(core.*.screen_ptr, i.x_pos, i.y_pos, core, head);
}

fn touches(screen: *const c.WScreen, x: c_int, y: c_int, core: *const c.WCoreWindow, head: c_int) c.Bool {
    const rect: Rect = .{ .x = x, .y = y, .w = core.width, .h = core.height };
    return @intFromBool(freespace.commonArea(rect, rectOfHead(screen, head)) != 0);
}

/// The next head in that direction, or -1. The direction is DIRECTION_...
export fn wGetHeadRelativeToCurrentHead(screen: *c.WScreen, current: c_int, direction: c_int) c_int {
    const wanted: heads.Direction = switch (direction) {
        c.DIRECTION_LEFT => .left,
        c.DIRECTION_RIGHT => .right,
        c.DIRECTION_UP => .up,
        c.DIRECTION_DOWN => .down,
        else => return -1,
    };
    const next = heads.next(known(screen), @intCast(current), rectOfHead(screen, current), wanted) orelse return -1;
    return @intCast(next);
}

export fn wGetHeadForPoint(screen: *c.WScreen, point: c.WMPoint) c_int {
    const head = heads.at(known(screen), .{ .x = point.x, .y = point.y }) orelse return screen.xine_info.primary_head;
    return @intCast(head);
}

export fn wGetHeadForPointerLocation(screen: *c.WScreen) c_int {
    var point: c.WMPoint = undefined;
    if (screen.xine_info.count == 0 or c.wQueryPointer(screen, null, &point.x, &point.y, null) == 0) {
        return screen.xine_info.primary_head;
    }
    return wGetHeadForPoint(screen, point);
}

export fn wGetRectForHead(screen: *const c.WScreen, head: c_int) c.WMRect {
    const all = known(screen);
    if (head >= 0 and head < all.len) return all[@intCast(head)];
    return .{
        .pos = .{ .x = 0, .y = 0 },
        .size = .{ .width = @intCast(screen.scr_width), .height = @intCast(screen.scr_height) },
    };
}

/// The part of the head that windows may use. `total` gets all of it, if it is not null.
export fn wGetUsableAreaForHead(screen: *c.WScreen, head: c_int, total: ?*c.WArea, without_icons: c.Bool) c.WArea {
    const rect = wGetRectForHead(screen, head);
    const all: c.WArea = .{
        .x1 = rect.pos.x,
        .y1 = rect.pos.y,
        .x2 = rect.pos.x + cast(c_int, rect.size.width),
        .y2 = rect.pos.y + cast(c_int, rect.size.height),
    };
    if (total) |t| t.* = all;

    var area = all;
    if (head >= 0 and head < @max(1, screen.xine_info.count)) {
        const i: usize = @intCast(head);
        area = if (without_icons != 0) screen.totalUsableArea[i] else screen.usableArea[i];
    }
    if (without_icons == 0 or screen.dock == null) return area;

    const dock: *const c.WDock = screen.dock;
    const offset = c.wPreferences.icon_size + c.DOCK_EXTRA_SPACE;
    if (c.wPreferences.no_window_over_dock != 0) {
        if (wAppIconTouchesHead(dock.icon_array[0], head) != 0) {
            if (dock.on_right_side) area.x2 -= offset else area.x1 += offset;
        }
    } else if (c.wPreferences.no_window_over_icons != 0 and c.wPreferences.icon_yard & c.IY_VERT != 0) {
        // The icons are next to the dock if both are on the same side
        const icons_on_right_side = c.wPreferences.icon_yard & c.IY_RIGHT != 0;
        if (dock.on_right_side and icons_on_right_side) area.x2 -= offset;
        if (!dock.on_right_side and !icons_on_right_side) area.x1 += offset;
    }
    return area;
}

export fn wGetPointToCenterRectInHead(screen: *c.WScreen, head: c_int, width: c_int, height: c_int) c.WMPoint {
    const rect = wGetRectForHead(screen, head);
    return .{ .x = center(rect.pos.x, rect.size.width, width), .y = center(rect.pos.y, rect.size.height, height) };
}

fn center(start: c_int, length: c_uint, size: c_int) c_int {
    // TODO: something that is larger than the head ends up far outside
    const space = length -% @as(c_uint, @bitCast(size));
    return start +% @as(c_int, @intCast(space / 2));
}

/// The smallest rectangle that has both in it.
export fn wGetRectUnion(a: *const c.WMRect, b: *const c.WMRect, result: *c.WMRect) void {
    const rect = heads.around(heads.rectOf(a.*), heads.rectOf(b.*));
    result.* = .{
        .pos = .{ .x = @intCast(rect.x), .y = @intCast(rect.y) },
        .size = .{ .width = @intCast(rect.w), .height = @intCast(rect.h) },
    };
}
