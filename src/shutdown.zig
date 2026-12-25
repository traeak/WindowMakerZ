//! The end of the window manager, for good or to start again. The windows of the programs
//! outlive it.

const std = @import("std");
const common = @import("common.zig");
const ewmh = @import("ewmh.zig");
const managed = @import("screen.zig");
const c = common.c;
const gpa = common.gpa;

/// Only returns with WSRestartPreparationMode. WSKillMode also closes all windows.
export fn Shutdown(mode: c.WShutdownMode) void {
    var number: c_int = 0;
    while (number < c.w_global.screen_count) : (number += 1) {
        const screen: *c.WScreen = c.wScreenWithNumber(number) orelse continue;
        if (screen.helper_pid != 0) _ = std.c.kill(screen.helper_pid, .KILL);
        c.wScreenSaveState(screen);
        if (mode == c.WSKillMode) closeWindows(screen) else RestoreDesktop(screen);
        managed.deinit(screen);
    }
    if (mode == c.WSRestartPreparationMode) return;
    c.wRunExitScript();
    c.Exit(0);
}

/// Gives the windows back to the root window, so that the next window manager finds them
/// as if we had never been here.
export fn RestoreDesktop(screen: *c.WScreen) void {
    if (screen.helper_pid > 0) {
        _ = std.c.kill(screen.helper_pid, .TERM);
        screen.helper_pid = 0;
    }

    c.wGrabServer();
    c.wDestroyInspectorPanels();
    releaseWindows(screen);
    c.wUngrabServer();

    c.wFocusPointer();
    c.wColormapInstallForWindow(screen, null);
    c.PropCleanUp(screen.root_win);
    ewmh.cleanUp(screen);
    c.wWaitForServer();
}

/// In an order that keeps the stacking: the highest level first, and each from the bottom.
fn releaseWindows(screen: *c.WScreen) void {
    var levels: std.ArrayList(*c.WCoreWindow) = .empty;
    defer levels.deinit(gpa);
    var iterator: c.WMBagIterator = null;
    var item = c.WMBagFirst(screen.stacking_list, &iterator);
    while (item) |top| : (item = c.WMBagNext(screen.stacking_list, &iterator)) {
        levels.append(gpa, @ptrCast(@alignCast(top))) catch common.oom();
    }

    while (levels.pop()) |top| {
        var core = top;
        while (@as(?*c.WCoreWindow, core.stacking.*.under)) |under| core = under;
        var next: ?*c.WCoreWindow = core;
        while (next) |current| {
            next = current.stacking.*.above;
            if (current.descriptor.parent_type != c.WCLASS_WINDOW) continue;
            const window: *c.WWindow = @ptrCast(@alignCast(current.descriptor.parent));
            const client = window.client_win;
            c.wUnmanageWindow(window, @intFromBool(!window.flags.internal_window), c.False);
            c.wMapWindowAgain(client);
        }
    }
}

/// Programs that do not know how to close a window lose their connection.
fn closeWindows(screen: *c.WScreen) void {
    var next: ?*c.WWindow = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (window.protocols.DELETE_WINDOW)
            c.wClientSendProtocol(window, c.w_global.atom.wm.delete_window, c.w_global.timestamp.last_event)
        else
            c.wClientKill(window);
    }
    c.wWaitForServer();
}
