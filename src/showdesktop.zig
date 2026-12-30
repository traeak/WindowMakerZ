//! Pagers can ask to show the desktop, and to bring the windows back.

const std = @import("std");
const common = @import("common.zig");
const Levels = @import("levels.zig").Levels;
const ewmh = @import("ewmh.zig");
const focus = @import("focus.zig");
const miniaturize = @import("miniaturize.zig");
const properties = @import("x11/properties.zig");
const screens = @import("screen.zig");
const stacking = @import("stacking.zig");
const window_zig = @import("window.zig");
const workspaces = @import("workspace.zig");
const c = common.c;
const gpa = common.gpa;
const Window = window_zig.Window;

pub fn tell(screen: *screens.Screen, shown: bool) void {
    properties.wSetNumber(screen.root_win, ewmh.atom(.showing_desktop), c.XA_CARDINAL, @intFromBool(shown));
}

/// Miniaturizing handles other events, and one of them can be the same message.
var is_hiding = false;

pub fn show(screen: *screens.Screen) void {
    if (is_hiding) return;
    const data = ewmh.dataOf(screen).?;
    if (data.hidden != null) return bringBack(screen);

    // Miniaturizing changes the focus and with it the order of the windows
    var windows: std.ArrayList(*Window) = .empty;
    var next: ?*Window = screen.focused_window;
    while (next) |window| : (next = window.prev) windows.append(gpa, window) catch common.oom();

    is_hiding = true;
    var hidden: usize = 0;
    for (windows.items) |window| {
        if (!isThere(screen, window) or window.flags.hidden or window.flags.miniaturized or
            common.hasAttribute(window, "skip_window_list")) continue;
        windows.items[hidden] = window;
        hidden += 1;
        window.flags.skip_next_animation = true;
        window.flags.net_show_desktop = true;
        miniaturize.wIconifyWindow(window);
    }
    is_hiding = false;

    windows.shrinkRetainingCapacity(hidden);
    data.hidden = windows.toOwnedSlice(gpa) catch common.oom();
    tell(screen, true);
}

fn isThere(screen: *const screens.Screen, window: *const Window) bool {
    return window_zig.wWindowIsThere(screen, window) != 0;
}

/// Those of the list that are still there, from top to bottom.
fn byStacking(screen: *screens.Screen, windows: []const *Window) std.ArrayList(*Window) {
    var sorted: std.ArrayList(*Window) = .empty;
    var cores = Levels.of(screen).fromTop();
    while (cores.next()) |core| {
        const window: *Window = window_zig.wWindowFor(core.window) orelse continue;
        if (std.mem.findScalar(*Window, windows, window) != null) sorted.append(gpa, window) catch common.oom();
    }
    return sorted;
}

/// Does nothing if the desktop is not shown.
///
/// This handles other events, so any window can be gone afterwards.
pub fn bringBack(screen: *screens.Screen) void {
    if (is_hiding) return;
    const data = ewmh.dataOf(screen).?;
    const windows = data.hidden orelse return;
    defer gpa.free(windows);
    const workspace = screen.current_workspace;
    // Each window that comes back is raised and gets the focus
    var sorted = byStacking(screen, windows);
    defer sorted.deinit(gpa);

    data.hidden = null;
    // The one that had the focus last comes last
    var left = windows.len;
    while (left > 0) {
        left -= 1;
        const window = windows[left];
        if (!isThere(screen, window) or !window.flags.net_show_desktop) continue;
        miniaturize.wDeiconifyWindow(window);
        if (!isThere(screen, window)) continue;
        window.flags.net_show_desktop = false;
        // A dialog came back with its owner already
        if (window.flags.mapped and !window.flags.focused) focus.wSetFocusTo(screen, window);
    }
    left = sorted.items.len;
    while (left > 0) {
        left -= 1;
        const window = sorted.items[left];
        if (isThere(screen, window) and !window.flags.miniaturized) stacking.wRaiseFrame(window.frame.*.core);
    }

    if (workspace != screen.current_workspace) workspaces.wWorkspaceChange(screen, workspace);

    // The last one can be on another workspace, if that was changed meanwhile
    for (windows) |window| if (isThere(screen, window) and window.flags.mapped) {
        if (!window.flags.focused) focus.wSetFocusTo(screen, window);
        break;
    };
    tell(screen, data.hidden != null);
}
