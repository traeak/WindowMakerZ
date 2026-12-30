//! What pagers and panels want to know: the workspaces, the windows and the one with the focus.

const std = @import("std");
const common = @import("common.zig");
const events = @import("x11/events.zig");
const notifications = @import("notifications.zig");
const Levels = @import("levels.zig").Levels;
const ewmh = @import("ewmh.zig");
const properties = @import("x11/properties.zig");
const reserved = @import("reserved.zig");
const screens = @import("screen.zig");
const window_zig = @import("window.zig");
const windowstates = @import("windowstates.zig");
const workspaces = @import("workspace.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const atom = ewmh.atom;

pub fn start(data: *ewmh.Data) void {
    const screen = data.screen;
    const observe = notifications.observe;
    observe(&notifications.managed, data, managed);
    observe(&notifications.unmanaged, data, unmanaged);
    observe(&notifications.changed_workspace, data, changedWorkspace);
    observe(&notifications.changed_state, data, changedState);
    observe(&notifications.changed_focus, data, changedFocus);
    observe(&notifications.changed_stacking, data, changedStacking);
    observe(&notifications.reset_stacking, data, resetStacking);

    observe(&notifications.workspace_created, data, workspacesChanged);
    observe(&notifications.workspace_destroyed, data, workspacesChanged);
    observe(&notifications.workspace_changed, data, workspaceChanged);
    observe(&notifications.workspace_renamed, data, workspaceRenamed);

    tellWindows(screen);
    tellStacking(screen, null);
    tellCount(screen);
    tellNames(screen);
}

fn managed(_: *ewmh.Data, window: *window_zig.Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    tellWindows(screen);
    tellStacking(screen, null);
    windowstates.tell(window, true);
    reserved.update(window);
}

fn unmanaged(_: *ewmh.Data, window: *window_zig.Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    tellWindows(screen);
    tellStacking(screen, window);
    windowstates.forget(window);
    reserved.forget(window);
}

fn changedStacking(_: *ewmh.Data, window: *window_zig.Window) void {
    tellStacking(window.screen_ptr, null);
    windowstates.tell(window, false);
}

fn changedFocus(data: *ewmh.Data, window: *window_zig.Window) void {
    tellFocus(data.screen);
    windowstates.tell(window, false);
}

fn changedWorkspace(_: *ewmh.Data, window: *window_zig.Window) void {
    windowstates.tellWorkspace(window);
    windowstates.tell(window, true);
}

fn changedState(_: *ewmh.Data, change: notifications.StateChange) void {
    windowstates.tell(change.window, change.is_omnipresent);
}

fn resetStacking(data: *ewmh.Data, screen: *screens.Screen) void {
    if (screen == data.screen) tellStacking(screen, null);
}

fn workspacesChanged(_: *ewmh.Data, screen: *screens.Screen) void {
    tellCount(screen);
    tellNames(screen);
    reserved.tellWorkarea(screen);
}

fn workspaceChanged(_: *ewmh.Data, screen: *screens.Screen) void {
    properties.wSetNumber(screen.root_win, atom(.current_desktop), c.XA_CARDINAL, screen.current_workspace);
}

fn workspaceRenamed(_: *ewmh.Data, name: notifications.WorkspaceName) void {
    tellNames(name.screen);
}

fn tellWindows(screen: *screens.Screen) void {
    var windows: std.ArrayList(c.Window) = .empty;
    defer windows.deinit(gpa);
    var next: ?*window_zig.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) windows.append(gpa, window.client_win) catch common.oom();
    properties.wSetNumbers(screen.root_win, atom(.client_list), c.XA_WINDOW, windows.items.ptr, cast(c_int, windows.items.len));
    events.wSendRequests();
}

/// From bottom to top. One that is about to go away can be left out.
fn tellStacking(screen: *screens.Screen, leave_out: ?*const window_zig.Window) void {
    var windows: std.ArrayList(c.Window) = .empty;
    defer windows.deinit(gpa);
    var cores = Levels.of(screen).fromTop();
    while (cores.next()) |core| {
        const window: *window_zig.Window = window_zig.wWindowFor(core.window) orelse continue;
        if (window != leave_out) windows.append(gpa, window.client_win) catch common.oom();
    }
    std.mem.reverse(c.Window, windows.items);
    properties.wSetNumbers(screen.root_win, atom(.client_list_stacking), c.XA_WINDOW, windows.items.ptr, cast(c_int, windows.items.len));
    events.wSendRequests();
}

fn tellFocus(screen: *screens.Screen) void {
    const first: ?*window_zig.Window = screen.focused_window;
    const window: c.Window = if (first != null and first.?.flags.focused) first.?.client_win else c.None;
    properties.wSetNumber(screen.root_win, atom(.active_window), c.XA_WINDOW, @bitCast(window));
}

/// Also if a wish for another number of workspaces failed.
pub fn tellCount(screen: *screens.Screen) void {
    properties.wSetNumber(screen.root_win, atom(.number_of_desktops), c.XA_CARDINAL, screen.workspace_count);
}

fn workspacesOf(screen: *const screens.Screen) []const [*c]workspaces.Workspace {
    return if (screen.workspace_count == 0) &.{} else screen.workspaces[0..cast(usize, screen.workspace_count)];
}

fn tellNames(screen: *screens.Screen) void {
    var names: std.ArrayList(u8) = .empty;
    defer names.deinit(gpa);
    // Each of them ends with a null byte
    for (workspacesOf(screen)) |workspace| {
        names.appendSlice(gpa, std.mem.span(workspace.*.name)) catch common.oom();
        names.append(gpa, 0) catch common.oom();
    }
    properties.wSetText(screen.root_win, atom(.desktop_names), atom(.utf8_string), names.items.ptr, cast(c_int, names.items.len));
}

/// A pager has changed the names, or we have.
pub fn takeNames(screen: *screens.Screen) void {
    var size: c_int = undefined;
    const names = properties.wGetText(screen.root_win, atom(.desktop_names), atom(.utf8_string), &size) orelse return;
    defer common.free(names);

    // The last one may lack its null byte, but wGetText() adds one.
    // Renaming writes the property again, so it must stop when there is nothing new.
    var at: usize = 0;
    var number: c_int = 0;
    while (number < screen.workspace_count and at < size) : (number += 1) {
        const name: [*:0]const u8 = @ptrCast(names + at);
        if (std.mem.orderZ(u8, name, screen.workspaces[@intCast(number)].*.name) != .eq) workspaces.wWorkspaceRename(screen, number, name);
        at += std.mem.len(name) + 1;
    }
}

/// Every workspace is as large as the screen.
pub fn tellSize(screen: *screens.Screen) void {
    if (screen.workspace_count == 0) return;
    const views = gpa.alloc(c_long, 2 * cast(usize, screen.workspace_count)) catch common.oom();
    defer gpa.free(views);
    @memset(views, 0);
    const size = [2]c_long{ screen.scr_width, screen.scr_height };
    properties.wSetNumbers(screen.root_win, atom(.desktop_geometry), c.XA_CARDINAL, &size, size.len);
    properties.wSetNumbers(screen.root_win, atom(.desktop_viewport), c.XA_CARDINAL, views.ptr, cast(c_int, views.len));
}

/// From before a restart, or -1.
pub fn lastWorkspace(screen: *const screens.Screen) c_int {
    const numbers = properties.wGetNumbers(screen.root_win, atom(.current_desktop), c.XA_CARDINAL, 1, null) orelse return -1;
    defer common.free(numbers);
    return @truncate(numbers[0]);
}
