//! The windows of other programs: putting them into a frame, moving them there,
//! giving them back, and telling them what happened.

const std = @import("std");
const common = @import("../common.zig");
const cores = @import("window.zig");
const display = @import("display.zig");
const c = common.c;
const events = @import("events.zig");
const framewin = @import("../framewin.zig");
const global = @import("../global.zig");
const icons = @import("../icon.zig");
const preferences = @import("../preferences.zig");
const screens = @import("../screen.zig");
const windows = @import("../window.zig");

/// A window of a program, before we manage it.
pub const Info = struct {
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    border_width: c_int,
    /// Nobody should manage it.
    unmanaged: bool,
    mapped: bool,

    // Only for x11/
    /// Null for windows that can show nothing.
    visual: ?*const c.Visual,
    depth: c_int,
    colormap: c.Colormap,
};

/// What we want to know about the windows of programs.
const client_events = c.StructureNotifyMask | c.PropertyChangeMask | c.EnterWindowMask | c.LeaveWindowMask |
    c.ColormapChangeMask | c.FocusChangeMask | c.VisibilityChangeMask;
const Window = windows.Window;

const has_shape = @hasDecl(c, "USE_XSHAPE");

/// What a program asks for. The mask says which of them, with the numbers of X.
pub const ConfigureRequest = struct {
    window: c.Window,
    value_mask: c_ulong,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    border_width: c_int,
    above: c.Window,
    detail: c_int,
};

/// What we want to know about a program that left its window in our hands. Buttons
/// that it does not use should not reach the frame either.
pub fn wClientTakeOver(window: *Window) void {
    window.event_mask = client_events;
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.event_mask = client_events;
    attributes.do_not_propagate_mask = c.ButtonPressMask | c.ButtonReleaseMask;
    attributes.save_under = c.False;
    _ = c.XChangeWindowAttributes(display.dpy, window.client_win, c.CWEventMask | c.CWDontPropagate | c.CWSaveUnder, &attributes);
    _ = c.XSetWindowBorderWidth(display.dpy, window.client_win, 0);
}

/// The window survives us, even in a frame of ours.
pub fn wClientKeepAlive(window: *const Window) void {
    _ = c.XAddToSaveSet(display.dpy, window.client_win);
}

/// The opposite of the last two. If the window leads others, we still want to know
/// when it goes away or changes.
pub fn wClientLetGo(window: *const Window, leads: bool) void {
    if (!window.flags.internal_window) _ = c.XRemoveFromSaveSet(display.dpy, window.client_win);
    const wanted: c_long = if (leads) c.StructureNotifyMask | c.PropertyChangeMask else c.NoEventMask;
    _ = c.XSelectInput(display.dpy, window.client_win, wanted);
    _ = c.XUngrabButton(display.dpy, c.AnyButton, c.AnyModifier, window.client_win);
    _ = c.XUngrabKey(display.dpy, c.AnyKey, c.AnyModifier, window.client_win);
}

pub fn wClientListen(window: *const Window) void {
    _ = c.XSelectInput(display.dpy, window.client_win, window.event_mask);
}

/// Until wClientListen(). A window that is unmapped, or moved to another parent, looks
/// as if the program had withdrawn it.
fn listenLess(window: *const Window) void {
    _ = c.XSelectInput(display.dpy, window.client_win, window.event_mask & ~@as(c_long, c.StructureNotifyMask));
}

pub fn wClientMap(window: *const Window) void {
    _ = c.XMapWindow(display.dpy, window.client_win);
}

pub fn wClientUnmap(window: *const Window) void {
    _ = c.XUnmapWindow(display.dpy, window.client_win);
}

/// Without an event for us. The same goes for the next ones.
pub fn wClientMapQuietly(window: *const Window) void {
    listenLess(window);
    wClientMap(window);
    wClientListen(window);
}

pub fn wClientUnmapQuietly(window: *const Window) void {
    listenLess(window);
    wClientUnmap(window);
    wClientListen(window);
}

pub fn wClientEnterFrameQuietly(window: *const Window) void {
    listenLess(window);
    wClientEnterFrame(window);
    wClientListen(window);
}

pub fn wClientEnterFrame(window: *const Window) void {
    const frame: *const framewin.Frame = window.frame.?;
    _ = c.XReparentWindow(display.dpy, window.client_win, frame.core.window, 0, frame.top_width);
}

/// Back to the root window. Where wManageWindow() finds the same place for the frame
/// again: gravity to the south means that the lower edges are in the same place, and
/// static gravity that the window itself is.
pub fn wClientRestore(window: *const Window) void {
    const screen: *const screens.Screen = window.screen_ptr;
    const frame: *const framewin.Frame = window.frame.?;
    const y = switch (window.normal_hints.?.win_gravity) {
        c.SouthWestGravity, c.SouthGravity, c.SouthEastGravity => window.frame_y +% frame.top_width +% frame.bottom_width,
        c.StaticGravity => window.frame_y +% frame.top_width,
        else => window.frame_y,
    };
    _ = c.XSetWindowBorderWidth(display.dpy, window.client_win, @bitCast(@as(c_int, window.old_border_width)));
    _ = c.XReparentWindow(display.dpy, window.client_win, screen.root_win, window.frame_x, y);
}

/// For a window that is no longer managed.
pub fn wMapWindowAgain(window: c.Window) void {
    _ = c.XMapWindow(display.dpy, window);
}

/// Inside of the frame.
pub fn wClientMove(window: *const Window, x: c_int, y: c_int) void {
    _ = c.XMoveWindow(display.dpy, window.client_win, x, y);
}

pub fn wClientResize(window: *const Window, width: c_int, height: c_int) void {
    _ = c.XResizeWindow(display.dpy, window.client_win, @bitCast(width), @bitCast(height));
}

/// Below the parts of the frame.
pub fn wClientLower(window: *const Window) void {
    _ = c.XLowerWindow(display.dpy, window.client_win);
}

/// Of the program that the window belongs to, if it runs on this computer. Otherwise, or if
/// the server does not know it, -1.
pub fn wClientPid(client: c.Window) c.pid_t {
    const connection = c.XGetXCBConnection(display.dpy);
    // To ask a server without the extension would end the connection
    const extension: ?*const c.xcb_query_extension_reply_t = c.xcb_get_extension_data(connection, &c.xcb_res_id);
    if (extension == null or extension.?.present == 0) return -1;

    const wanted: c.xcb_res_client_id_spec_t = .{ .client = @intCast(client), .mask = c.XCB_RES_CLIENT_ID_MASK_LOCAL_CLIENT_PID };
    var failure: ?*c.xcb_generic_error_t = null;
    const answer: ?*c.xcb_res_query_client_ids_reply_t = c.xcb_res_query_client_ids_reply(connection, c.xcb_res_query_client_ids(connection, 1, &wanted), @ptrCast(&failure));
    // The window may be gone
    defer std.c.free(failure);
    defer std.c.free(answer);

    var ids = c.xcb_res_query_client_ids_ids_iterator(answer orelse return -1);
    while (ids.rem > 0) : (c.xcb_res_client_id_value_next(&ids)) {
        const id: *const c.xcb_res_client_id_value_t = ids.data;
        if (id.spec.mask & c.XCB_RES_CLIENT_ID_MASK_LOCAL_CLIENT_PID == 0) continue;
        if (c.xcb_res_client_id_value_value_length(id) == 0) continue;
        return @bitCast(c.xcb_res_client_id_value_value(id)[0]);
    }
    return -1;
}

/// Where the window is on the screen.
pub fn wClientOrigin(window: *const Window, x: *c_int, y: *c_int) void {
    const screen: *const screens.Screen = window.screen_ptr;
    var child: c.Window = undefined;
    _ = c.XTranslateCoordinates(display.dpy, window.client_win, screen.root_win, 0, 0, x, y, &child);
}

pub fn wClientKill(window: *const Window) void {
    _ = c.XKillClient(display.dpy, window.client_win);
    _ = c.XFlush(display.dpy);
}

/// The size and position on the screen, which the program cannot find out by itself.
pub fn wWindowSynthConfigureNotify(window: *const Window) void {
    const frame: *const framewin.Frame = window.frame.?;
    var event = std.mem.zeroes(c.XEvent);
    event.xconfigure = .{
        .type = c.ConfigureNotify,
        .display = display.dpy,
        .event = window.client_win,
        .window = window.client_win,
        .x = window.client.x,
        .y = window.client.y,
        .width = @intCast(window.client.width),
        .height = @intCast(window.client.height),
        .border_width = window.old_border_width,
        .above = if (common.hasTitlebar(window)) (if (frame.titlebar) |titlebar| titlebar.window else c.None) else c.None,
        .override_redirect = c.False,
    };
    _ = c.XSendEvent(display.dpy, window.client_win, c.False, c.StructureNotifyMask, &event);
    _ = c.XFlush(display.dpy);
}

/// A message of WM_PROTOCOLS.
pub fn wClientSendProtocol(window: *const Window, protocol: c.Atom, time: c.Time) void {
    events.sendMessage(window.client_win, global.atom.wm.protocols, .{ @bitCast(protocol), @bitCast(time), 0, 0, 0 });
    _ = c.XSync(display.dpy, c.False);
}

/// A message of the menu of a program.
pub fn wSendMenuMessage(window: c.Window, what: c_int, tag: c_int) void {
    events.sendMessage(window, global.atom.wmaker.menu, .{ @bitCast(global.timestamp.last_event), what, tag, 0, 0 });
    _ = c.XFlush(display.dpy);
}

/// What the program asks for a window that we do not manage.
pub fn wConfigureUnmanaged(request: *const ConfigureRequest) void {
    var changes: c.XWindowChanges = .{
        .x = request.x,
        .y = request.y,
        .width = request.width,
        .height = request.height,
        .border_width = request.border_width,
        .sibling = request.above,
        .stack_mode = request.detail,
    };
    _ = c.XConfigureWindow(display.dpy, request.window, @intCast(request.value_mask), &changes);
}

const Geometry = struct { root: c.Window, x: c_int, y: c_int, width: c_uint, height: c_uint };

fn geometryOf(window: c.Window) ?Geometry {
    var place: Geometry = undefined;
    var border: c_uint = undefined;
    var depth: c_uint = undefined;
    const found = c.XGetGeometry(display.dpy, window, &place.root, &place.x, &place.y, &place.width, &place.height, &border, &depth);
    return if (found != 0) place else null;
}

/// Whether anybody still has the window.
pub fn wWindowExists(window: c.Window) bool {
    return geometryOf(window) != null;
}

/// The window can also be a pixmap.
pub fn wGetPlace(window: c.Window, x: *c_int, y: *c_int, width: *c_uint, height: *c_uint) bool {
    const place = geometryOf(window) orelse return false;
    x.* = place.x;
    y.* = place.y;
    width.* = place.width;
    height.* = place.height;
    return true;
}

/// None if the window is gone.
pub fn wRootOf(window: c.Window) c.Window {
    return if (geometryOf(window)) |place| place.root else c.None;
}

/// For any window; nobody has to manage it. Null if it is gone.
pub fn wGetWindowInfo(window: c.Window) ?Info {
    var attributes: c.XWindowAttributes = undefined;
    if (c.XGetWindowAttributes(display.dpy, window, &attributes) == 0) return null;
    return .{
        .x = attributes.x,
        .y = attributes.y,
        .width = attributes.width,
        .height = attributes.height,
        .border_width = attributes.border_width,
        .unmanaged = attributes.override_redirect != 0,
        .mapped = attributes.map_state != c.IsUnmapped,
        .visual = attributes.visual,
        .depth = attributes.depth,
        .colormap = attributes.colormap,
    };
}

/// The lowest one is the first. Not all of them have to be ours. NULL if the window is
/// gone; otherwise free them with free().
pub fn wChildrenOf(window: c.Window, count: *c_uint) ?[*]c.Window {
    var root: c.Window = undefined;
    var parent: c.Window = undefined;
    var children: ?[*]c.Window = null;
    count.* = 0;
    if (c.XQueryTree(display.dpy, window, &root, &parent, &children, count) == 0) return null;
    defer _ = c.XFree(children);
    const list = common.allocate(c.Window, @max(1, count.*));
    if (count.* > 0) @memcpy(list, children.?[0..count.*]);
    return list.ptr;
}

/// Tell us when the window that leads others goes away or changes, too. Returns
/// False if it is gone.
pub fn wListenToLeader(window: c.Window) bool {
    var attributes: c.XWindowAttributes = undefined;
    if (c.XGetWindowAttributes(display.dpy, window, &attributes) == 0) return false;
    _ = c.XSelectInput(display.dpy, window, attributes.your_event_mask | c.PropertyChangeMask | c.StructureNotifyMask);
    return true;
}

/// The window that stands for a group of windows without a leader. See
/// createFakeWindowGroupLeader().
pub fn wCreateFakeLeader(screen: *const screens.Screen) c.Window {
    return c.XCreateSimpleWindow(display.dpy, screen.root_win, 10, 10, 10, 10, 0, 0, 0);
}

pub fn wDestroyFakeLeader(leader: c.Window) void {
    _ = c.XDestroyWindow(display.dpy, leader);
}

/// Put the window that a program supplies as its icon in the middle of ours.
/// Returns false if it is gone.
pub fn wIconTakeWindow(icon: *const icons.Icon) bool {
    const window = icon.icon_win;
    var root: c.Window = undefined;
    var x: c_int = undefined;
    var y: c_int = undefined;
    var width: c_uint = undefined;
    var height: c_uint = undefined;
    var border: c_uint = undefined;
    var depth: c_uint = undefined;
    if (c.XGetGeometry(display.dpy, window, &root, &x, &y, &width, &height, &border, &depth) == 0) return false;
    const size: c_int = preferences.icon_size;
    _ = c.XSetWindowBorderWidth(display.dpy, window, 0);
    _ = c.XReparentWindow(
        display.dpy,
        window,
        icon.core.window,
        @divTrunc(size - @as(c_int, @intCast(width)), 2),
        @divTrunc(size - @as(c_int, @intCast(height)), 2),
    );
    _ = c.XMapWindow(display.dpy, window);
    _ = c.XAddToSaveSet(display.dpy, window);
    return true;
}

pub fn wIconReturnWindow(icon: *const icons.Icon, x: c_int, y: c_int) void {
    const screen: *const screens.Screen = icon.core.screen_ptr;
    _ = c.XUnmapWindow(display.dpy, icon.icon_win);
    _ = c.XReparentWindow(display.dpy, icon.icon_win, screen.root_win, x, y);
}

/// Whether the program handles clicks in the window of the icon itself.
pub fn wIconWindowWantsClicks(icon: *const icons.Icon) bool {
    var attributes: c.XWindowAttributes = undefined;
    if (c.XGetWindowAttributes(display.dpy, icon.icon_win, &attributes) == 0) return false;
    return attributes.all_event_masks & c.ButtonPressMask != 0;
}

/// Also asks for an event when that changes.
pub fn wClientIsShaped(client: c.Window) bool {
    if (!has_shape or !global.xext.shape.supported) return false;
    c.XShapeSelectInput(display.dpy, client, c.ShapeNotifyMask);
    var shaped: c.Bool = c.False;
    var clipped: c.Bool = undefined;
    var position: [4]c_int = undefined;
    var size: [4]c_uint = undefined;
    _ = c.XShapeQueryExtents(
        display.dpy,
        client,
        &shaped,
        &position[0],
        &position[1],
        &size[0],
        &size[1],
        &clipped,
        &position[2],
        &position[3],
        &size[2],
        &size[3],
    );
    return shaped != c.False;
}

/// The frame takes the shape of the window, with the title bar and the resize bar.
pub fn wWindowSetShape(window: *const Window) void {
    if (!has_shape) return;
    const frame: *const framewin.Frame = window.frame.?;
    const core: *const cores.Core = frame.core;
    var bars: [2]c.XRectangle = undefined;
    var count: usize = 0;
    if (common.hasTitlebar(window)) {
        bars[count] = bar(core, -1, frame.top_width);
        count += 1;
    }
    if (common.hasResizebar(window)) {
        bars[count] = bar(core, core.height - frame.bottom_width, frame.bottom_width);
        count += 1;
    }
    if (count > 0) c.XShapeCombineRectangles(display.dpy, core.window, c.ShapeBounding, 0, 0, &bars, @intCast(count), c.ShapeSet, c.Unsorted);
    c.XShapeCombineShape(
        display.dpy,
        core.window,
        c.ShapeBounding,
        0,
        frame.top_width,
        window.client_win,
        c.ShapeBounding,
        if (count > 0) c.ShapeUnion else c.ShapeSet,
    );
    _ = c.XFlush(display.dpy);
}

/// The frame takes clicks only where the program does, or everywhere.
pub fn wWindowSetInput(window: *const Window, like_client: bool) void {
    if (!has_shape or !global.xext.shape.supported) return;
    const frame: *const framewin.Frame = window.frame.?;
    if (like_client) {
        c.XShapeCombineShape(display.dpy, frame.core.window, c.ShapeInput, 0, frame.top_width, window.client_win, c.ShapeInput, c.ShapeSet);
    } else c.XShapeCombineMask(display.dpy, frame.core.window, c.ShapeInput, 0, 0, c.None, c.ShapeSet);
}

/// With the border.
fn bar(core: *const cores.Core, y: c_int, height: c_int) c.XRectangle {
    return .{ .x = -1, .y = @truncate(y), .width = @truncate(@as(c_uint, @bitCast(core.width + 2))), .height = @truncate(@as(c_uint, @bitCast(height + 1))) };
}

pub fn wWindowClearShape(window: *const Window) void {
    if (!has_shape) return;
    const frame: *const framewin.Frame = window.frame.?;
    c.XShapeCombineMask(display.dpy, frame.core.window, c.ShapeBounding, 0, frame.top_width, c.None, c.ShapeSet);
    _ = c.XFlush(display.dpy);
}
