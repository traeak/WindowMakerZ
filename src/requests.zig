//! What pagers and programs ask for with the messages of EWMH.

const std = @import("std");
const common = @import("common.zig");
const closing = @import("closing.zig");
const client = @import("client.zig");
const attention = @import("attention.zig");
const cursors = @import("x11/cursors.zig");
const events_zig = @import("x11/events.zig");
const ewmh = @import("ewmh.zig");
const focus = @import("focus.zig");
const fullscreen = @import("fullscreen.zig");
const global = @import("global.zig");
const input = @import("x11/input.zig");
const movewindow = @import("movewindow.zig");
const pagerinfo = @import("pagerinfo.zig");
const resizewindow = @import("resizewindow.zig");
const screens = @import("screen.zig");
const showdesktop = @import("showdesktop.zig");
const startup = @import("startup.zig");
const windowhints = @import("windowhints.zig");
const windowicon = @import("windowicon.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const windowstates = @import("windowstates.zig");
const workspaces = @import("workspace.zig");
const c = common.c;
const atom = ewmh.atom;
const hasAttribute = common.hasAttribute;

/// Returns whether the message was one of these.
pub fn received(event: *const events_zig.Event) bool {
    if (closing.isAnswer(event)) return true;
    if (startup.wScreenForWindow(event.window)) |screen| if (forScreen(screen, event)) return true;
    const window: *windows.Window = windows.wWindowFor(event.window) orelse {
        if (event.message_type != atom(.request_frame_extents)) return false;
        windowhints.guessFrameExtents(event.window);
        return true;
    };
    return forWindow(window, event);
}

pub fn rootPropertyChanged(screen: *screens.Screen, property: c.Atom) void {
    if (property == atom(.desktop_names)) pagerinfo.takeNames(screen);
}

fn forScreen(screen: *screens.Screen, event: *const events_zig.Event) bool {
    const kind = event.message_type;
    const first = event.data.l[0];
    if (kind == atom(.current_desktop)) {
        workspaces.goTo(screen, @truncate(first));
    } else if (kind == atom(.number_of_desktops)) {
        setWorkspaceCount(screen, first);
    } else if (kind == atom(.showing_desktop)) {
        if (@as(c_int, @truncate(first)) != 0) showdesktop.show(screen) else showdesktop.bringBack(screen);
    } else if (kind == atom(.desktop_names)) {
        pagerinfo.takeNames(screen);
    } else return false;
    return true;
}

fn setWorkspaceCount(screen: *screens.Screen, wanted: c_long) void {
    const count = screen.workspaceCount();
    if (wanted > count) return workspaces.wWorkspaceMake(screen, @truncate(wanted -% count));
    var number = count - 1;
    while (number >= wanted) : (number -= 1) {
        // There may be windows on it
        if (!workspaces.wWorkspaceDelete(screen, number)) return pagerinfo.tellCount(screen);
    }
}

fn forWindow(window: *windows.Window, event: *const events_zig.Event) bool {
    const kind = event.message_type;
    const data = &event.data.l;
    if (kind == atom(.active_window)) {
        activate(window, data[0]);
    } else if (kind == atom(.close_window)) {
        if (!hasAttribute(window, "no_closable") and window.protocols.DELETE_WINDOW) {
            closing.ask(window, global.timestamp.last_event);
        }
    } else if (kind == atom(.wm_state)) {
        windowstates.request(window, @truncate(data[0]), @bitCast(data[1]), @bitCast(data[2]));
    } else if (kind == atom(.wm_handled_icons) or kind == atom(.wm_icon_geometry)) {
        windowicon.updatePlace(window);
    } else if (kind == atom(.wm_desktop)) {
        moveToWorkspace(window, data[0]);
    } else if (kind == atom(.wm_moveresize)) {
        moveOrResize(window, data);
    } else if (kind == atom(.moveresize_window)) {
        place(window, data);
    } else if (kind == atom(.wm_ping)) {
        closing.offerToKill(window);
    } else if (kind == atom(.restack_window)) {
        restack(window, data);
    } else if (kind == atom(.request_frame_extents)) {
        windowhints.wNETFrameExtents(window);
    } else if (@hasDecl(c, "USE_XINERAMA") and kind == atom(.wm_fullscreen_monitors)) {
        const source: c_ulong = @bitCast(data[4]);
        if (source > 1) {
            common.warning(@src(), "_NET_WM_FULLSCREEN_MONITORS source indication %ld not supported", .{source});
        }
        fullscreen.onMonitors(window, @bitCast(data[0]), @bitCast(data[1]), @bitCast(data[2]), @bitCast(data[3]));
    } else return false;
    return true;
}

/// Programs should not take the user to another workspace, unless a pager asks for it or the
/// settings of the window allow it. The user can see that they want it, though.
fn activate(window: *windows.Window, source: c_long) void {
    const from_pager = 2;
    const screen: *screens.Screen = window.screen_ptr;
    if (!workspaces.isOnVisible(window) and source != from_pager and
        !hasAttribute(window, "focus_across_wksp")) return attention.want(window);
    showdesktop.bringBack(screen);
    // That handles other events, and this window can go away
    if (windows.wWindowIsThere(screen, window)) _ = focus.wMakeWindowVisible(window);
}

fn moveToWorkspace(window: *windows.Window, wanted: c_long) void {
    if (wanted == -1) return windows.wWindowSetOmnipresent(window, true);
    if (common.isOmnipresent(window)) windows.wWindowSetOmnipresent(window, false);
    windowplace.wWindowChangeWorkspace(window, @truncate(wanted));
}

/// Like a program does it with its own window, but the gravity can be another one.
fn place(window: *windows.Window, data: *const [5]c_long) void {
    const given: c_ulong = @bitCast(data[0]);
    const gravity: c_int = @intCast(given & 0xff);
    // Our own dialogs have none
    const hints = window.normal_hints orelse return;
    const usual = hints.win_gravity;
    if (gravity != 0) hints.win_gravity = gravity;
    // The window may get other hints meanwhile, but not lose them
    defer window.normal_hints.?.win_gravity = usual;
    client.wClientConfigure(window, &.{
        .window = window.client_win,
        .value_mask = (given >> 8) & (c.CWX | c.CWY | c.CWWidth | c.CWHeight),
        .x = @truncate(data[1]),
        .y = @truncate(data[2]),
        .width = @truncate(data[3]),
        .height = @truncate(data[4]),
        .border_width = 0,
        .above = c.None,
        .detail = c.Above,
    });
}

/// Above or below another one, or all.
fn restack(window: *windows.Window, data: *const [5]c_long) void {
    if (data[2] < c.Above or data[2] > c.Opposite) return;
    // X only knows siblings, and those are our frames
    const sibling: ?*windows.Window = windows.wWindowFor(@bitCast(data[1]));
    if (data[1] != c.None and sibling == null) return;
    client.wClientConfigure(window, &.{
        .window = window.client_win,
        .value_mask = c.CWStackMode | if (sibling != null) @as(c_ulong, c.CWSibling) else 0,
        .x = 0,
        .y = 0,
        .width = 0,
        .height = 0,
        .border_width = 0,
        .above = @bitCast(data[1]),
        .detail = @truncate(data[2]),
    });
}

/// Programs that draw their own title bar let us do it when the user drags that.
fn moveOrResize(window: *windows.Window, data: *const [5]c_long) void {
    const x: c_int = @truncate(data[0]);
    const y: c_int = @truncate(data[1]);
    const direction: c_int = @truncate(data[2]);
    const button: c_int = @truncate(data[3]);
    const frame = window.frame.?.core.window;
    if (direction == ewmh.moveresize.cancel) {
        if (window.asked_drag != null) input.wSendButtonRelease(frame, @bitCast(button), x, y);
        return;
    }
    if (window.asked_drag != null) return;

    // The button may be released already
    var pressed: c_uint = undefined;
    if (!input.wQueryPointer(window.screen_ptr, null, null, null, &pressed)) return;
    const expected: c_uint = switch (button) {
        1 => c.Button1Mask,
        2 => c.Button2Mask,
        3 => c.Button3Mask,
        else => 0,
    };
    if (expected != 0 and pressed & expected == 0) return;

    const moves = direction == ewmh.moveresize.move;
    if (moves) {
        if (!common.isMovable(window)) return;
    } else if (direction > ewmh.moveresize.size_left or !common.isResizable(window) or window.flags.shaded) return;

    const events = c.ButtonReleaseMask | c.PointerMotionMask | c.ButtonPressMask;
    if (!input.wGrabPointer(frame, false, events, cursors.shapes.normal)) return;
    window.asked_drag = direction;

    var event: events_zig.Event = .{
        .type = c.MotionNotify,
        .window = frame,
        .x_root = x,
        .y_root = y,
        .x11 = std.mem.zeroes(c.XEvent),
    };
    if (moves) _ = movewindow.wMouseMoveWindow(window, &event) else resizewindow.wMouseResizeWindow(window, &event);
}
