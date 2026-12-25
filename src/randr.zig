//! What happens to the dock, the clips, the icons and the windows when monitors come and
//! go. Finding out where the monitors are is in x11/monitors.zig.

const common = @import("common.zig");
const reserved = @import("reserved.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const Rect = @import("freespace.zig").Rect;
const rectOf = @import("heads.zig").rectOf;

/// A change consists of many events. This many milliseconds after the last one we look.
const delay = 100;

comptime {
    if (@hasDecl(c, "USE_RANDR")) {
        @export(&init, .{ .name = "wRandRInit" });
        @export(&teardown, .{ .name = "wRandRTeardown" });
        @export(&monitorsChanged, .{ .name = "wMonitorsChanged" });
    }
}

fn init(screen: *c.WScreen) callconv(.c) void {
    if (c.wWatchMonitors(screen) != 0) readMonitors(screen);
}

fn teardown(screen: *c.WScreen) callconv(.c) void {
    if (screen.randr_state == null) return;
    stopTimer(screen);
    c.wForgetMonitors(screen);
}

fn monitorsChanged(screen: *c.WScreen) callconv(.c) void {
    stopTimer(screen);
    screen.randr_debounce_timer = c.WMAddTimerHandler(delay, settled, screen);
}

fn stopTimer(screen: *c.WScreen) void {
    if (screen.randr_debounce_timer != null) c.WMDeleteTimerHandler(screen.randr_debounce_timer);
    screen.randr_debounce_timer = null;
}

fn settled(data: ?*anyopaque) callconv(.c) void {
    const screen: *c.WScreen = @ptrCast(@alignCast(data));
    screen.randr_debounce_timer = null;
    if (c.wUpdateMonitors(screen) == 0) return;

    const old_primary = screen.xine_info.primary_head;
    readMonitors(screen);
    if (screen.dock) |dock| {
        const primary_changed = screen.xine_info.primary_head != old_primary;
        if ((primary_changed and c.wPreferences.keep_dock_on_primary_head != 0) or
            dock.*.x_pos < 0 or dock.*.x_pos >= screen.scr_width) c.wDockSwap(dock);
    }
    if (!c.wPreferences.flags.noclip) {
        for (screen.workspaces[0..@intCast(screen.workspace_count)]) |workspace| {
            if (workspace.*.clip) |clip| c.wClipSnapToHead(clip);
        }
    }
    c.wScreenUpdateUsableArea(screen);
    reserved.tellWorkarea(screen);
    bringWindowsInside(screen);
    c.wArrangeIcons(screen, c.True);
}

/// The places of the monitors, and as a start all of each is usable.
fn readMonitors(screen: *c.WScreen) void {
    var places: [c.MAX_MONITORS]c.WMRect = undefined;
    var primary: c_int = undefined;
    var count: usize = @intCast(c.wListMonitors(screen, &places, &primary));
    if (count == 0) {
        // There is always at least one
        places[0] = .{
            .pos = .{ .x = 0, .y = 0 },
            .size = .{ .width = @intCast(screen.scr_width), .height = @intCast(screen.scr_height) },
        };
        count = 1;
    }

    const known = &screen.xine_info;
    if (known.screens != null) c.wfree(known.screens);
    known.screens = (gpa.dupe(c.WMRect, places[0..count]) catch common.oom()).ptr;
    known.count = @intCast(count);
    known.primary_head = primary;
    c.wGetScreenSize(screen.screen, &screen.scr_width, &screen.scr_height, null);

    c.wfree(screen.usableArea);
    c.wfree(screen.totalUsableArea);
    const usable = gpa.alloc(c.WArea, count) catch common.oom();
    for (usable, places[0..count]) |*area, place| area.* = .{
        .x1 = place.pos.x,
        .y1 = place.pos.y,
        .x2 = place.pos.x + cast(c_int, place.size.width),
        .y2 = place.pos.y + cast(c_int, place.size.height),
    };
    screen.usableArea = usable.ptr;
    screen.totalUsableArea = (gpa.dupe(c.WArea, usable) catch common.oom()).ptr;
}

/// Those that are not completely on one monitor.
fn bringWindowsInside(screen: *c.WScreen) void {
    var next: ?*c.WWindow = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (!window.flags.mapped or window.flags.hidden) continue;
        const border: i64 = if (common.hasBorder(window)) screen.frame_border_width else 0;
        const core = window.frame.*.core;
        const rect: Rect = .{
            .x = window.frame_x - border,
            .y = window.frame_y - border,
            .w = core.*.width + 2 * border,
            .h = core.*.height + 2 * border,
        };
        const heads = screen.xine_info.screens[0..@intCast(screen.xine_info.count)];
        const inside = for (heads) |head| {
            if (contains(rectOf(head), rect)) break true;
        } else false;
        if (!inside) c.wWindowSnapToHead(window);
    }
}

fn contains(outer: Rect, inner: Rect) bool {
    return inner.x >= outer.x and inner.y >= outer.y and
        inner.x + inner.w <= outer.x + outer.w and inner.y + inner.h <= outer.y + outer.h;
}
