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
        if (!xinerama.wWindowTouchesHead(windows.wWindowFor(area.window), head)) continue;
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

/// Only the space on the monitors where the window is counts.
pub fn moved(window: *windows.Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    const data = ewmh.dataOf(screen) orelse return;
    if (screen.xine_info.count() < 2) return;
    for (data.areas.items) |area| if (area.window == window.client_win) return screens.wScreenUpdateUsableArea(screen);
}

/// What programs were told last.
pub const Told = struct {
    areas: []geometry.Area = &.{},
    desktops: usize = 0,

    fn isSame(told: *const Told, areas: []const geometry.Area, desktops: usize) bool {
        if (told.desktops != desktops or told.areas.len != areas.len) return false;
        for (told.areas, areas) |a, b| if (!std.meta.eql(a, b)) return false;
        return true;
    }
};

/// The usable part of each monitor. There are two properties, because the standard one has
/// only one area for each workspace. Toolkits also compare that with monitors where the
/// workspace is not, so it is around all of them, even if they have workspaces of their own.
pub fn tellWorkarea(screen: *screens.Screen) void {
    const data = ewmh.dataOf(screen) orelse return;
    const usable = screen.usable.?.icons;
    const desktops = cast(usize, @max(1, screen.workspaceCount()));
    if (data.told.isSame(usable, desktops)) return;

    const each = gpa.alloc([4]c_long, usable.len) catch common.oom();
    defer gpa.free(each);
    var all = usable[0];
    for (usable, each) |area, *numbers| {
        numbers.* = numbersOf(area);
        all.x1 = @min(all.x1, area.x1);
        all.y1 = @min(all.y1, area.y1);
        all.x2 = @max(all.x2, area.x2);
        all.y2 = @max(all.y2, area.y2);
    }
    for (0..desktops) |i| properties.wSetNumbers(screen.root_win, ofDesktop(i), c.XA_CARDINAL, each.ptr, cast(c_int, 4 * each.len));
    for (desktops..@max(desktops, data.told.desktops)) |i| properties.wDeleteProperty(screen.root_win, ofDesktop(i));

    // Programs look at both when this one changes
    const areas = gpa.alloc([4]c_long, desktops) catch common.oom();
    defer gpa.free(areas);
    @memset(areas, numbersOf(all));
    properties.wSetNumbers(screen.root_win, atom(.workarea), c.XA_CARDINAL, areas.ptr, cast(c_int, 4 * desktops));

    gpa.free(data.told.areas);
    data.told = .{ .areas = gpa.dupe(geometry.Area, usable) catch common.oom(), .desktops = desktops };
}

pub fn cleanUp(screen: *screens.Screen) void {
    const data = ewmh.dataOf(screen) orelse return;
    for (0..data.told.desktops) |i| properties.wDeleteProperty(screen.root_win, ofDesktop(i));
}

fn numbersOf(area: geometry.Area) [4]c_long {
    return .{ area.x1, area.y1, area.x2 -% area.x1, area.y2 -% area.y1 };
}

/// From GNOME, but others know it, too.
fn ofDesktop(number: usize) c.Atom {
    var text: [40]u8 = undefined;
    return properties.wAtom(std.fmt.bufPrintSentinel(&text, "_GTK_WORKAREAS_D{d}", .{number}, 0) catch unreachable);
}
