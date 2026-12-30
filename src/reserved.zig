//! The parts of a screen that panels and docks of others reserve for themselves.

const std = @import("std");
const common = @import("common.zig");
const ewmh = @import("ewmh.zig");
const geometry = @import("geometry.zig");
const properties = @import("x11/properties.zig");
const screens = @import("screen.zig");
const windows = @import("window.zig");
const xinerama = @import("xinerama.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const atom = ewmh.atom;

/// The space at each edge of the whole screen, not of a monitor.
pub const Area = struct { window: c.Window, left: c_int, right: c_int, top: c_int, bottom: c_int };

/// Reads what the window reserves.
pub fn update(window: *windows.Window) void {
    const data = ewmh.dataOf(window.screen_ptr).?;
    remove(data, window.client_win);
    add(data, window.client_win);
    screens.wScreenUpdateUsableArea(window.screen_ptr);
}

pub fn forget(window: *windows.Window) void {
    remove(ewmh.dataOf(window.screen_ptr).?, window.client_win);
    screens.wScreenUpdateUsableArea(window.screen_ptr);
}

fn add(data: *ewmh.Data, window: c.Window) void {
    // The second one also says which part of the edge it means. We take all of it, which is good
    // enough to place and maximize windows
    const numbers = properties.wGetNumbers(window, atom(.wm_strut), c.XA_CARDINAL, 4, null) orelse
        properties.wGetNumbers(window, atom(.wm_strut_partial), c.XA_CARDINAL, 4, null) orelse return;
    defer common.free(numbers);
    data.areas.append(gpa, .{
        .window = window,
        .left = @truncate(numbers[0]),
        .right = @truncate(numbers[1]),
        .top = @truncate(numbers[2]),
        .bottom = @truncate(numbers[3]),
    }) catch common.oom();
}

fn remove(data: *ewmh.Data, window: c.Window) void {
    for (data.areas.items, 0..) |area, i| if (area.window == window) {
        _ = data.areas.swapRemove(i);
        return;
    };
}

/// What is left of a monitor, or null if nobody reserves a part of it.
pub fn freeArea(screen: *screens.Screen, head: c_int) ?geometry.Area {
    const data = ewmh.dataOf(screen) orelse return null;
    var left: c_int = 0;
    var right: c_int = 0;
    var top: c_int = 0;
    var bottom: c_int = 0;
    for (data.areas.items) |area| {
        if (xinerama.wWindowTouchesHead(windows.wWindowFor(area.window), head) == 0) continue;
        left = @max(left, area.left);
        right = @max(right, area.right);
        top = @max(top, area.top);
        bottom = @max(bottom, area.bottom);
    }
    if (left == 0 and right == 0 and top == 0 and bottom == 0) return null;

    // The numbers count from the edges of the whole screen, also if the monitor is somewhere
    // else on it. They can be anything
    const rect = xinerama.wGetRectForHead(screen, head);
    return .{
        .x1 = if (left != 0) left else rect.pos.x,
        .y1 = if (top != 0) top else rect.pos.y,
        .x2 = if (right != 0) screen.scr_width -% right else rect.pos.x +% @as(c_int, @bitCast(rect.size.width)),
        .y2 = if (bottom != 0) screen.scr_height -% bottom else rect.pos.y +% @as(c_int, @bitCast(rect.size.height)),
    };
}

/// One area around the usable parts of all monitors, for each workspace.
pub fn tellWorkarea(screen: *screens.Screen) void {
    if (screen.netdata == null) return;
    var all: geometry.Area = .{ .x1 = 0, .y1 = 0, .x2 = screen.scr_width, .y2 = screen.scr_height };
    if (xinerama.UsableAreas.of(screen)) |usable| {
        all = usable.icons[0];
        for (usable.icons) |area| {
            all.x1 = @min(all.x1, area.x1);
            all.y1 = @min(all.y1, area.y1);
            all.x2 = @max(all.x2, area.x2);
            all.y2 = @max(all.y2, area.y2);
        }
    }
    const count = cast(usize, if (screen.workspace_count == 0) 1 else screen.workspace_count);
    const areas = gpa.alloc([4]c_long, count) catch common.oom();
    defer gpa.free(areas);
    @memset(areas, .{ all.x1, all.y1, all.x2 -% all.x1, all.y2 -% all.y1 });
    properties.wSetNumbers(screen.root_win, atom(.workarea), c.XA_CARDINAL, areas.ptr, cast(c_int, 4 * count));
}
