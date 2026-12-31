//! What happens to the dock, the clips, the icons and the windows when monitors come and
//! go. Finding out where the monitors are is in x11/monitors.zig.

const common = @import("common.zig");
const display = @import("x11/display.zig");
const monitors = @import("x11/monitors.zig");
const timers = @import("timers.zig");
const reserved = @import("reserved.zig");
const arrange = @import("arrange.zig");
const docks = @import("dock.zig");
const geometry = @import("geometry.zig");
const maximize = @import("maximize.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const xinerama = @import("xinerama.zig");
const workspaces = @import("workspace.zig");
const cast = common.cast;
const gpa = common.gpa;

/// A change consists of many events. This many milliseconds after the last one we look.
const delay = 100;

pub fn init(screen: *screens.Screen) void {
    if (monitors.watch(screen)) _ = readMonitors(screen);
}

pub fn teardown(screen: *screens.Screen) void {
    if (screen.randr_state == null) return;
    timers.stop(&screen.randr_debounce_timer);
    monitors.forget(screen);
}

pub fn monitorsChanged(screen: *screens.Screen) void {
    timers.stop(&screen.randr_debounce_timer);
    screen.randr_debounce_timer = timers.start(delay, screen, settled);
}

fn settled(screen: *screens.Screen) void {
    screen.randr_debounce_timer = 0;
    if (!monitors.update(screen)) return;

    const old_primary = screen.xine_info.primary_head;
    const has_monitors = readMonitors(screen);
    if (screen.dock) |dock| {
        const primary_changed = screen.xine_info.primary_head != old_primary;
        if ((primary_changed and preferences.keep_dock_on_primary_head) or
            dock.x_pos < 0 or dock.x_pos >= screen.scr_width) docks.wDockSwap(dock);
    }
    screens.wScreenUpdateUsableArea(screen);
    reserved.tellWorkarea(screen);
    if (has_monitors) {
        workspaces.updateSets(screen);
        if (!preferences.flags.noclip) for (screen.workspace_sets.items) |set| {
            if (set.head != null) docks.wClipSnapToHead(docks.shownClip(screen, set).?);
        };
        fitMaximizedWindows(screen);
        bringWindowsInside(screen);
    }
    arrange.wArrangeIcons(screen, true);
}

/// The places of the monitors, and as a start all of each is usable. Returns whether one is on.
fn readMonitors(screen: *screens.Screen) bool {
    var places: [monitors.max_monitors]geometry.Rect = undefined;
    var names: [monitors.max_monitors]monitors.Name = undefined;
    var primary: c_int = undefined;
    var count: usize = @intCast(monitors.list(screen, &places, &names, &primary));
    const known = &screen.xine_info;
    const has_monitors = count > 0;
    if (!has_monitors) {
        // There is always at least one
        places[0] = .{
            .pos = .{ .x = 0, .y = 0 },
            .size = .{ .width = @intCast(screen.scr_width), .height = @intCast(screen.scr_height) },
        };
        count = 1;
        // The workspaces stay as they are
        if (known.names.len > 0) names[0] = known.names[0] else names[0] = @splat(0);
    }

    gpa.free(known.names);
    known.names = gpa.dupe(monitors.Name, names[0..count]) catch common.oom();
    gpa.free(known.rects);
    known.rects = gpa.dupe(geometry.Rect, places[0..count]) catch common.oom();
    known.primary_head = primary;
    display.wGetScreenSize(screen.screen, &screen.scr_width, &screen.scr_height, null);

    const usable = gpa.alloc(geometry.Area, count) catch common.oom();
    for (usable, places[0..count]) |*area, place| area.* = .{
        .x1 = place.pos.x,
        .y1 = place.pos.y,
        .x2 = place.pos.x + cast(c_int, place.size.width),
        .y2 = place.pos.y + cast(c_int, place.size.height),
    };
    xinerama.UsableAreas.set(screen, usable);
    return has_monitors;
}

/// Maximized ones have the size of the monitor.
fn fitMaximizedWindows(screen: *screens.Screen) void {
    // Those that leave room for the others come last
    for ([_]bool{ false, true }) |leaves_room| {
        var next: ?*windows.Window = screen.focused_window;
        while (next) |window| : (next = window.prev) {
            if (window.flags.maximized.maximus == leaves_room) maximize.fitAgain(window);
        }
    }
}

/// Those that are not completely on one monitor.
fn bringWindowsInside(screen: *screens.Screen) void {
    var next: ?*windows.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (!window.flags.mapped or window.flags.hidden) continue;
        // The title bar is outside on purpose
        const maximized = window.flags.maximized;
        if ((maximized.vertical or maximized.maximus) and common.hasAttribute(window, "full_maximize")) continue;
        windowplace.bringInside(window);
    }
}
