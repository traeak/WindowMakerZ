//! What pagers and panels want to know: the workspaces, the windows and the one with the focus.

const std = @import("std");
const common = @import("common.zig");
const ewmh = @import("ewmh.zig");
const reserved = @import("reserved.zig");
const windowstates = @import("windowstates.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const atom = ewmh.atom;
const Notification = ?*c.WMNotification;

pub fn start(data: *ewmh.Data) void {
    const screen = data.screen;
    c.WMAddNotificationObserver(managed, data, c.WMNManaged, null);
    c.WMAddNotificationObserver(unmanaged, data, c.WMNUnmanaged, null);
    c.WMAddNotificationObserver(changedWorkspace, data, c.WMNChangedWorkspace, null);
    c.WMAddNotificationObserver(changedState, data, c.WMNChangedState, null);
    c.WMAddNotificationObserver(changedFocus, data, c.WMNChangedFocus, null);
    c.WMAddNotificationObserver(changedStacking, data, c.WMNChangedStacking, null);
    c.WMAddNotificationObserver(resetStacking, data, c.WMNResetStacking, screen);

    c.WMAddNotificationObserver(workspacesChanged, data, c.WMNWorkspaceCreated, null);
    c.WMAddNotificationObserver(workspacesChanged, data, c.WMNWorkspaceDestroyed, null);
    c.WMAddNotificationObserver(workspaceChanged, data, c.WMNWorkspaceChanged, null);
    c.WMAddNotificationObserver(workspaceRenamed, data, c.WMNWorkspaceNameChanged, null);

    tellWindows(screen);
    tellStacking(screen, null);
    tellCount(screen);
    tellNames(screen);
}

fn windowOf(notification: Notification) ?*c.WWindow {
    return @ptrCast(@alignCast(c.WMGetNotificationObject(notification)));
}

fn screenOf(notification: Notification) *c.WScreen {
    return @ptrCast(@alignCast(c.WMGetNotificationObject(notification)));
}

fn managed(_: ?*anyopaque, notification: Notification) callconv(.c) void {
    const window = windowOf(notification) orelse return;
    const screen: *c.WScreen = window.screen_ptr;
    tellWindows(screen);
    tellStacking(screen, null);
    windowstates.tell(window, true);
    reserved.update(window);
}

fn unmanaged(_: ?*anyopaque, notification: Notification) callconv(.c) void {
    const window = windowOf(notification) orelse return;
    const screen: *c.WScreen = window.screen_ptr;
    tellWindows(screen);
    tellStacking(screen, window);
    windowstates.forget(window);
    reserved.forget(window);
}

fn changedStacking(_: ?*anyopaque, notification: Notification) callconv(.c) void {
    const window = windowOf(notification) orelse return;
    tellStacking(window.screen_ptr, null);
    windowstates.tell(window, false);
}

fn changedFocus(data: ?*anyopaque, notification: Notification) callconv(.c) void {
    const window = windowOf(notification) orelse return;
    tellFocus(@as(*ewmh.Data, @ptrCast(@alignCast(data))).screen);
    windowstates.tell(window, false);
}

fn changedWorkspace(_: ?*anyopaque, notification: Notification) callconv(.c) void {
    const window = windowOf(notification) orelse return;
    windowstates.tellWorkspace(window);
    windowstates.tell(window, true);
}

fn changedState(_: ?*anyopaque, notification: Notification) callconv(.c) void {
    const window = windowOf(notification) orelse return;
    const what: [*:0]const u8 = @ptrCast(c.WMGetNotificationClientData(notification));
    windowstates.tell(window, std.mem.orderZ(u8, what, "omnipresent") == .eq);
}

fn resetStacking(data: ?*anyopaque, _: Notification) callconv(.c) void {
    tellStacking(@as(*ewmh.Data, @ptrCast(@alignCast(data))).screen, null);
}

fn workspacesChanged(_: ?*anyopaque, notification: Notification) callconv(.c) void {
    const screen = screenOf(notification);
    tellCount(screen);
    tellNames(screen);
    reserved.tellWorkarea(screen);
}

fn workspaceChanged(_: ?*anyopaque, notification: Notification) callconv(.c) void {
    const screen = screenOf(notification);
    c.wSetNumber(screen.root_win, atom(.current_desktop), c.XA_CARDINAL, screen.current_workspace);
}

fn workspaceRenamed(_: ?*anyopaque, notification: Notification) callconv(.c) void {
    tellNames(screenOf(notification));
}

fn tellWindows(screen: *c.WScreen) void {
    var windows: std.ArrayList(c.Window) = .empty;
    defer windows.deinit(gpa);
    var next: ?*c.WWindow = screen.focused_window;
    while (next) |window| : (next = window.prev) windows.append(gpa, window.client_win) catch common.oom();
    c.wSetNumbers(screen.root_win, atom(.client_list), c.XA_WINDOW, windows.items.ptr, cast(c_int, windows.items.len));
    c.wSendRequests();
}

/// From bottom to top. One that is about to go away can be left out.
fn tellStacking(screen: *c.WScreen, leave_out: ?*const c.WWindow) void {
    var windows: std.ArrayList(c.Window) = .empty;
    defer windows.deinit(gpa);
    var iterator: c.WMBagIterator = undefined;
    var item = c.WMBagLast(screen.stacking_list, &iterator);
    while (iterator != null) : (item = c.WMBagPrevious(screen.stacking_list, &iterator)) {
        var next: ?*c.WCoreWindow = @ptrCast(@alignCast(item));
        while (next) |core| : (next = core.stacking.*.under) {
            const window: *c.WWindow = c.wWindowFor(core.window) orelse continue;
            if (window != leave_out) windows.append(gpa, window.client_win) catch common.oom();
        }
    }
    std.mem.reverse(c.Window, windows.items);
    c.wSetNumbers(screen.root_win, atom(.client_list_stacking), c.XA_WINDOW, windows.items.ptr, cast(c_int, windows.items.len));
    c.wSendRequests();
}

fn tellFocus(screen: *c.WScreen) void {
    const first: ?*c.WWindow = screen.focused_window;
    const window: c.Window = if (first != null and first.?.flags.focused) first.?.client_win else c.None;
    c.wSetNumber(screen.root_win, atom(.active_window), c.XA_WINDOW, @bitCast(window));
}

/// Also if a wish for another number of workspaces failed.
pub fn tellCount(screen: *c.WScreen) void {
    c.wSetNumber(screen.root_win, atom(.number_of_desktops), c.XA_CARDINAL, screen.workspace_count);
}

fn workspacesOf(screen: *const c.WScreen) []const [*c]c.WWorkspace {
    return if (screen.workspace_count == 0) &.{} else screen.workspaces[0..cast(usize, screen.workspace_count)];
}

fn tellNames(screen: *c.WScreen) void {
    var names: std.ArrayList(u8) = .empty;
    defer names.deinit(gpa);
    // Each of them ends with a null byte
    for (workspacesOf(screen)) |workspace| {
        names.appendSlice(gpa, std.mem.span(workspace.*.name)) catch common.oom();
        names.append(gpa, 0) catch common.oom();
    }
    c.wSetText(screen.root_win, atom(.desktop_names), atom(.utf8_string), names.items.ptr, cast(c_int, names.items.len));
}

/// A pager has changed the names, or we have.
pub fn takeNames(screen: *c.WScreen) void {
    var size: c_int = undefined;
    const names = c.wGetText(screen.root_win, atom(.desktop_names), atom(.utf8_string), &size) orelse return;
    defer c.wfree(names);

    // The last one may lack its null byte, but wGetText() adds one.
    // Renaming writes the property again, so it must stop when there is nothing new.
    var at: usize = 0;
    var number: c_int = 0;
    while (number < screen.workspace_count and at < size) : (number += 1) {
        const name: [*:0]const u8 = @ptrCast(names + at);
        if (std.mem.orderZ(u8, name, screen.workspaces[@intCast(number)].*.name) != .eq) c.wWorkspaceRename(screen, number, name);
        at += std.mem.len(name) + 1;
    }
}

/// Every workspace is as large as the screen.
pub fn tellSize(screen: *c.WScreen) void {
    if (screen.workspace_count == 0) return;
    const views = gpa.alloc(c_long, 2 * cast(usize, screen.workspace_count)) catch common.oom();
    defer gpa.free(views);
    @memset(views, 0);
    const size = [2]c_long{ screen.scr_width, screen.scr_height };
    c.wSetNumbers(screen.root_win, atom(.desktop_geometry), c.XA_CARDINAL, &size, size.len);
    c.wSetNumbers(screen.root_win, atom(.desktop_viewport), c.XA_CARDINAL, views.ptr, cast(c_int, views.len));
}

/// From before a restart, or -1.
pub fn lastWorkspace(screen: *const c.WScreen) c_int {
    const numbers = c.wGetNumbers(screen.root_win, atom(.current_desktop), c.XA_CARDINAL, 1, null) orelse return -1;
    defer c.wfree(numbers);
    return @truncate(numbers[0]);
}
