//! Windows that cover everything on a monitor, without a title bar.

const common = @import("common.zig");
const focus = @import("focus.zig");
const geometry = @import("geometry.zig");
const maximize = @import("maximize.zig");
const notifications = @import("notifications.zig");
const screens = @import("screen.zig");
const stacking = @import("stacking.zig");
const windowframe = @import("windowframe.zig");
const windowlevels = @import("windowlevels.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const xinerama = @import("xinerama.zig");
const cast = common.cast;

fn changed(window: *windows.Window) void {
    notifications.changed_state.tell(.{ .window = window });
}

fn begin(window: *windows.Window) void {
    window.flags.fullscreen = true;
    windowframe.wWindowConfigureBorders(window);
    stacking.ChangeStackingLevel(window.frame.?.core, windowlevels.fullscreen);
}

fn saveGeometry(window: *windows.Window) void {
    const core = window.frame.?.core;
    window.bfs_geometry = .{
        .x = window.frame_x,
        .y = window.frame_y,
        .width = @bitCast(core.width),
        .height = @bitCast(core.height),
    };
}

fn cover(window: *windows.Window, rect: geometry.Rect) void {
    windowplace.wWindowConfigure(window, rect.pos.x, rect.pos.y, cast(c_int, rect.size.width), cast(c_int, rect.size.height));
}

/// From the monitor with the top edge to that with the bottom edge, and so on. All of them
/// come from the program.
pub fn onMonitors(window: *windows.Window, top: c_ulong, bottom: c_ulong, left: c_ulong, right: c_ulong) void {
    const screen: *screens.Screen = window.screen_ptr;
    const monitors = [_]c_ulong{ top, bottom, left, right };
    const heads = xinerama.known(screen);
    for (monitors) |monitor| if (monitor >= heads.len) {
        window.flags.fullscreen_monitors[0] = -1;
        return;
    };
    for (&window.flags.fullscreen_monitors, monitors) |*known, monitor| known.* = cast(c_long, monitor);

    // Programs usually ask for fullscreen first. Then we know the old geometry already
    const was_fullscreen = window.flags.fullscreen;
    begin(window);
    if (!was_fullscreen) saveGeometry(window);

    var rect = heads[top];
    for (monitors[1..]) |monitor| xinerama.wGetRectUnion(&rect, &heads[monitor], &rect);
    cover(window, rect);

    if (!was_fullscreen) screen.bfs_focused_window = screen.focused_window;
    focus.wSetFocusTo(screen, window);
    changed(window);
}

pub fn enter(window: *windows.Window) void {
    if (window.flags.fullscreen) return;
    const screen: *screens.Screen = window.screen_ptr;
    begin(window);
    saveGeometry(window);
    cover(window, xinerama.wGetRectForHead(screen, xinerama.wGetHeadForWindow(window)));

    screen.bfs_focused_window = screen.focused_window;
    focus.wSetFocusTo(screen, window);
    changed(window);
}

/// It is on another monitor now, or its monitor has another size.
pub fn fitAgain(window: *windows.Window) void {
    if (window.flags.fullscreen) cover(window, xinerama.wGetRectForHead(window.screen_ptr, xinerama.wGetHeadForWindow(window)));
}

pub fn leave(window: *windows.Window) void {
    if (!window.flags.fullscreen) return;
    window.flags.fullscreen = false;

    const core = window.frame.?.core;
    if (core.stacking.?.window_level == windowlevels.fullscreen) {
        stacking.ChangeStackingLevel(core, if (common.hasAttribute(window, "sunken"))
            windowlevels.sunken
        else if (common.hasAttribute(window, "floating"))
            windowlevels.floating
        else
            windowlevels.normal);
    }
    const old = window.bfs_geometry;
    windowplace.wWindowConfigure(window, old.x, old.y, @bitCast(old.width), @bitCast(old.height));
    windowframe.wWindowConfigureBorders(window);
    if (window.flags.monitors_changed) maximize.fitAgain(window);
    changed(window);

    const screen: *screens.Screen = window.screen_ptr;
    if (screen.bfs_focused_window == null) return;
    focus.wSetFocusTo(screen, screen.bfs_focused_window);
    screen.bfs_focused_window = null;
}
