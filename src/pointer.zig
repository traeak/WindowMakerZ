//! What happens when the pointer moves: windows get the focus and come up, and the corners
//! of the monitors start programs.

const std = @import("std");
const common = @import("common.zig");
const timers = @import("timers.zig");
const colormap = @import("x11/colormap.zig");
const balloon = @import("balloon.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const main = @import("main.zig");
const menus = @import("menu.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const stacking = @import("stacking.zig");
const startup = @import("startup.zig");
const windows = @import("window.zig");
const xinerama = @import("xinerama.zig");
const c = common.c;
const hasAttribute = common.hasAttribute;
const Corner = @import("corners.zig").Corner;
const Monitor = @import("corners.zig").Monitor;

/// The pointer is in another window now.
pub fn entered(event: *events.Event) void {
    const screen: *screens.Screen = startup.wScreenForRootWindow(event.root) orelse return;

    const object: ?*objects.Object = objects.wObjectOf(event.window);
    if (object) |known| if (known.handle_enternotify) |handle| handle(known, event);

    if (windows.wWindowFor(event.window)) |window| {
        const in_frame = window.frame.*.core.*.window == event.window;
        if (preferences.focus_mode == preferences.focus.sloppy and in_frame and !screen.flags.doing_alt_tab) follow(screen, window);
        if (preferences.colormap_mode == preferences.colormaps.pointer) {
            colormap.wColormapInstallForWindow(screen, if (window.client_win == event.window) window else null);
        }
    } else {
        if (preferences.colormap_mode == preferences.colormaps.pointer) colormap.wColormapInstallForWindow(screen, null);
        if (event.root == event.window) timers.stop(&screen.autoRaiseTimer);
    }

    if (event.window == event.root and event.detail == c.NotifyAncestor and preferences.focus_mode != preferences.focus.click) {
        focus.wSetFocusTo(screen, screen.focused_window);
    }
    if (@hasDecl(c, "BALLOON_TEXT")) balloon.wBalloonEnteredObject(screen, object);
}

/// The window comes up after a while, also if it had the focus before: the pointer may
/// have been on the root window for a moment.
fn follow(screen: *screens.Screen, window: *windows.Window) void {
    const can_focus = !hasAttribute(window, "no_focusable");
    if (!window.flags.focused and can_focus) focus.wSetFocusTo(screen, window);
    timers.stop(&screen.autoRaiseTimer);
    if (preferences.raise_delay != 0 and can_focus) {
        screen.autoRaiseWindow = window.frame.*.core.*.window;
        screen.autoRaiseTimer = timers.start(preferences.raise_delay, screen, raise);
    }
}

fn raise(screen: *screens.Screen) void {
    screen.autoRaiseTimer = 0;
    const window: *windows.Window = windows.wWindowFor(screen.autoRaiseWindow) orelse return;
    if (window.flags.destroyed or !window.flags.focused) return;
    stacking.wRaiseFrame(window.frame.*.core);
    // Another window may be under the pointer now
    events.wWaitForServer();
}

pub fn moved(event: *const events.Event) void {
    if (preferences.scrollable_menus == 0 and preferences.hot_corners == 0) return;
    const screen: *screens.Screen = startup.wScreenForRootWindow(event.root) orelse return;
    const x, const y = .{ event.x_root, event.y_root };
    const rect = xinerama.wGetRectForHead(screen, xinerama.wGetHeadForPoint(screen, .{ .x = x, .y = y }));
    const monitor: Monitor = .{
        .x = rect.pos.x,
        .y = rect.pos.y,
        .width = @bitCast(rect.size.width),
        .height = @bitCast(rect.size.height),
    };
    if (preferences.hot_corners != 0) watchCorners(screen, monitor, x, y);
    if (preferences.scrollable_menus != 0) {
        const at_edge = x <= monitor.x + 1 or x >= monitor.x + monitor.width - 2 or
            y <= monitor.y + 1 or y >= monitor.y + monitor.height - 2;
        if (!screen.flags.jump_back_pending and !at_edge) return;
        if (menus.wMenuUnderPointer(screen)) |menu| menus.wMenuScroll(menu);
    }
}

/// The pointer has to stay in the corner for a while.
fn watchCorners(screen: *screens.Screen, monitor: Monitor, x: c_int, y: c_int) void {
    const size = preferences.hot_corner_edge;
    const corner: Corner = @fromBackingInt(@intCast(screen.flags.in_hot_corner));
    if (corner == .none) {
        const now = monitor.cornerAt(size, x, y);
        screen.flags.in_hot_corner = @backingInt(now);
        if (now != .none and screen.hot_corner_timer == 0) {
            screen.hot_corner_timer = timers.start(preferences.hot_corner_delay, screen, runCorner);
        }
    } else if (!monitor.isIn(corner, size, x, y)) {
        screen.flags.in_hot_corner = @backingInt(Corner.none);
        timers.stop(&screen.hot_corner_timer);
    }
}

fn runCorner(screen: *screens.Screen) void {
    screen.hot_corner_timer = 0;
    const corner = screen.flags.in_hot_corner;
    if (corner == @backingInt(Corner.none)) return;
    if (preferences.hot_corner_actions[corner - 1]) |command| main.ExecuteShellCommand(screen, command);
}
