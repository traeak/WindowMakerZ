//! The end of the window manager, for good or to start again. The windows of the programs
//! outlive it.

const std = @import("std");
const common = @import("common.zig");
const ewmh = @import("ewmh.zig");
const managed = @import("screen.zig");
const colormap = @import("x11/colormap.zig");
const cores = @import("x11/window.zig");
const events = @import("x11/events.zig");
const global = @import("global.zig");
const input = @import("x11/input.zig");
const inspector = @import("inspector.zig");
const loop = @import("loop.zig");
const main = @import("main.zig");
const pagerinfo = @import("pagerinfo.zig");
const properties = @import("x11/properties.zig");
const stack = @import("stack.zig");
const startup = @import("startup.zig");
const unmanage = @import("unmanage.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const x11_client = @import("x11/client.zig");
const c = common.c;
const gpa = common.gpa;

/// `kill` also closes all windows.
pub const Mode = enum { exit, kill, restart };

/// Only returns for a restart.
pub fn Shutdown(mode: Mode) void {
    var number: c_int = 0;
    while (number < global.screen_count) : (number += 1) {
        const screen: *managed.Screen = startup.wScreenWithNumber(number) orelse continue;
        if (screen.helper_pid != 0) _ = std.c.kill(screen.helper_pid, .KILL);
        managed.wScreenSaveState(screen);
        // Without the windows, the focus goes elsewhere
        const workspace = workspaces.active(screen);
        if (mode == .kill) closeWindows(screen) else RestoreDesktop(screen);
        // The start looks at it to come back here
        if (mode == .restart) pagerinfo.tellCurrent(screen, workspace);
        managed.deinit(screen);
    }
    if (mode == .restart) return;
    loop.wRunExitScript();
    main.Exit(0);
}

/// Gives the windows back to the root window, so that the next window manager finds them
/// as if we had never been here.
pub fn RestoreDesktop(screen: *managed.Screen) void {
    if (screen.helper_pid > 0) {
        _ = std.c.kill(screen.helper_pid, .TERM);
        screen.helper_pid = 0;
    }

    input.wGrabServer();
    inspector.wDestroyInspectorPanels();
    releaseWindows(screen);
    input.wUngrabServer();

    input.wFocusPointer();
    colormap.wColormapInstallForWindow(screen, null);
    properties.PropCleanUp(screen.root_win);
    ewmh.cleanUp(screen);
    events.wWaitForServer();
}

/// In an order that keeps the stacking: the highest level first, and each from the bottom.
fn releaseWindows(screen: *managed.Screen) void {
    // Their miniwindows and the icons of their programs go with them, and those can be anywhere
    // in the order. So nothing may be released while we go through it
    var all: std.ArrayList(*windows.Window) = .empty;
    defer all.deinit(gpa);

    const levels = screen.levels.entries.items;
    var left = levels.len;
    while (left > 0) {
        left -= 1;
        var next: ?*cores.Core = stack.lowest(levels[left].top);
        while (next) |core| : (next = stack.above(core)) switch (core.descriptor.owner) {
            .window => |window| all.append(gpa, window) catch common.oom(),
            else => {},
        };
    }
    for (all.items) |window| {
        const client = window.client_win;
        unmanage.wUnmanageWindow(window, if (window.flags.internal_window) .left_alone else .restored);
        x11_client.wMapWindowAgain(client);
    }
}

/// Programs that do not know how to close a window lose their connection.
fn closeWindows(screen: *managed.Screen) void {
    var next: ?*windows.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (window.protocols.DELETE_WINDOW)
            x11_client.wClientSendProtocol(window, global.atom.wm.delete_window, global.timestamp.last_event)
        else
            x11_client.wClientKill(window);
    }
    events.wWaitForServer();
}
