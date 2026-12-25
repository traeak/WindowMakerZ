//! What happens when the pointer moves: windows get the focus and come up, and the corners
//! of the monitors start programs.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const hasAttribute = common.hasAttribute;
const Corner = @import("corners.zig").Corner;
const Monitor = @import("corners.zig").Monitor;

/// The pointer is in another window now.
pub fn entered(event: *c.WEvent) void {
    const screen: *c.WScreen = c.wScreenForRootWindow(event.root) orelse return;

    const object: ?*c.WObjDescriptor = c.wObjectOf(event.window);
    if (object) |known| if (known.handle_enternotify) |handle| handle(known, event);

    if (@as(?*c.WWindow, c.wWindowFor(event.window))) |window| {
        const in_frame = window.frame.*.core.*.window == event.window;
        if (c.wPreferences.focus_mode == c.WKF_SLOPPY and in_frame and !screen.flags.doing_alt_tab) follow(screen, window);
        if (c.wPreferences.colormap_mode == c.WCM_POINTER) {
            c.wColormapInstallForWindow(screen, if (window.client_win == event.window) window else null);
        }
    } else {
        if (c.wPreferences.colormap_mode == c.WCM_POINTER) c.wColormapInstallForWindow(screen, null);
        if (event.root == event.window) stopTimer(&screen.autoRaiseTimer);
    }

    if (event.window == event.root and event.detail == c.NotifyAncestor and c.wPreferences.focus_mode != c.WKF_CLICK) {
        c.wSetFocusTo(screen, screen.focused_window);
    }
    if (@hasDecl(c, "BALLOON_TEXT")) c.wBalloonEnteredObject(screen, object);
}

/// The window comes up after a while, also if it had the focus before: the pointer may
/// have been on the root window for a moment.
fn follow(screen: *c.WScreen, window: *c.WWindow) void {
    const can_focus = !hasAttribute(window, "no_focusable");
    if (!window.flags.focused and can_focus) c.wSetFocusTo(screen, window);
    stopTimer(&screen.autoRaiseTimer);
    if (c.wPreferences.raise_delay != 0 and can_focus) {
        screen.autoRaiseWindow = window.frame.*.core.*.window;
        screen.autoRaiseTimer = c.WMAddTimerHandler(c.wPreferences.raise_delay, raise, screen);
    }
}

fn stopTimer(timer: *c.WMHandlerID) void {
    if (timer.* != null) c.WMDeleteTimerHandler(timer.*);
    timer.* = null;
}

fn raise(data: ?*anyopaque) callconv(.c) void {
    const screen: *c.WScreen = @ptrCast(@alignCast(data));
    screen.autoRaiseTimer = null;
    const window: *c.WWindow = c.wWindowFor(screen.autoRaiseWindow) orelse return;
    if (window.flags.destroyed or !window.flags.focused) return;
    c.wRaiseFrame(window.frame.*.core);
    // Another window may be under the pointer now
    c.wWaitForServer();
}

pub fn moved(event: *const c.WEvent) void {
    if (c.wPreferences.scrollable_menus == 0 and c.wPreferences.hot_corners == 0) return;
    const screen: *c.WScreen = c.wScreenForRootWindow(event.root) orelse return;
    const x, const y = .{ event.x_root, event.y_root };
    const rect = c.wGetRectForHead(screen, c.wGetHeadForPoint(screen, .{ .x = x, .y = y }));
    const monitor: Monitor = .{
        .x = rect.pos.x,
        .y = rect.pos.y,
        .width = @bitCast(rect.size.width),
        .height = @bitCast(rect.size.height),
    };
    if (c.wPreferences.hot_corners != 0) watchCorners(screen, monitor, x, y);
    if (c.wPreferences.scrollable_menus != 0) {
        const at_edge = x <= monitor.x + 1 or x >= monitor.x + monitor.width - 2 or
            y <= monitor.y + 1 or y >= monitor.y + monitor.height - 2;
        if (!screen.flags.jump_back_pending and !at_edge) return;
        if (@as(?*c.WMenu, c.wMenuUnderPointer(screen))) |menu| c.wMenuScroll(menu);
    }
}

/// The pointer has to stay in the corner for a while.
fn watchCorners(screen: *c.WScreen, monitor: Monitor, x: c_int, y: c_int) void {
    const size = c.wPreferences.hot_corner_edge;
    const corner: Corner = @fromBackingInt(@intCast(screen.flags.in_hot_corner));
    if (corner == .none) {
        const now = monitor.cornerAt(size, x, y);
        screen.flags.in_hot_corner = @backingInt(now);
        if (now != .none and screen.hot_corner_timer == null) {
            screen.hot_corner_timer = c.WMAddTimerHandler(c.wPreferences.hot_corner_delay, runCorner, screen);
        }
    } else if (!monitor.isIn(corner, size, x, y)) {
        screen.flags.in_hot_corner = @backingInt(Corner.none);
        stopTimer(&screen.hot_corner_timer);
    }
}

fn runCorner(data: ?*anyopaque) callconv(.c) void {
    const screen: *c.WScreen = @ptrCast(@alignCast(data));
    screen.hot_corner_timer = null;
    const corner = screen.flags.in_hot_corner;
    if (corner == @backingInt(Corner.none)) return;
    if (c.wPreferences.hot_corner_actions[corner - 1]) |command| c.ExecuteShellCommand(screen, command);
}
