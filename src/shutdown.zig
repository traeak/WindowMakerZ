//! The end of the window manager, for good or to start again. The windows of the programs
//! outlive it.

const std = @import("std");
const common = @import("common.zig");
const Levels = @import("levels.zig").Levels;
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
const properties = @import("x11/properties.zig");
const startup = @import("startup.zig");
const unmanage = @import("unmanage.zig");
const windows = @import("window.zig");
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
        if (mode == .kill) closeWindows(screen) else RestoreDesktop(screen);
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
    // They leave the order while we go through it
    const levels = gpa.dupe(Levels.Entry, Levels.of(screen).entries.items) catch common.oom();
    defer gpa.free(levels);

    var left = levels.len;
    while (left > 0) {
        left -= 1;
        var core = levels[left].top;
        while (@as(?*cores.Core, core.stacking.*.under)) |under| core = under;
        var next: ?*cores.Core = core;
        while (next) |current| {
            next = current.stacking.*.above;
            if (current.descriptor.parent_type != .window) continue;
            const window: *windows.Window = @ptrCast(@alignCast(current.descriptor.parent));
            const client = window.client_win;
            unmanage.wUnmanageWindow(window, @intFromBool(!window.flags.internal_window), c.False);
            x11_client.wMapWindowAgain(client);
        }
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
