//! A window without widgets, and what the window manager gets to know about it.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;

const program = "Magnify";

/// Never visible, but all windows belong to it. The window manager takes them as one program by that.
var leader: c.Window = c.None;

fn atom(display: *c.Display, name: [*:0]const u8) c.Atom {
    return c.XInternAtom(display, name, c.False);
}

/// Has to be called before there are windows. The arguments are those of the program.
pub fn createLeader(display: *c.Display, arguments: []const [*:0]const u8) void {
    leader = c.XCreateSimpleWindow(display, c.XDefaultRootWindow(display), -1, -1, 1, 1, 0, 0, 0);
    introduce(display, leader, "groupLeader");
    _ = c.XSetCommand(display, leader, @ptrCast(@constCast(arguments.ptr)), @intCast(arguments.len));
}

fn introduce(display: *c.Display, window: c.Window, name: [*:0]const u8) void {
    var class: c.XClassHint = .{ .res_name = @constCast(name), .res_class = @constCast(program) };
    _ = c.XSetClassHint(display, window, &class);
    var hints = std.mem.zeroes(c.XWMHints);
    hints.flags = c.WindowGroupHint;
    hints.window_group = leader;
    _ = c.XSetWMHints(display, window, &hints);
}

/// Not visible yet.
pub fn create(display: *c.Display, width: c_int, height: c_int, background: c_ulong, title: [:0]const u8) c.Window {
    const window = c.XCreateSimpleWindow(display, c.XDefaultRootWindow(display), 0, 0, @intCast(width), @intCast(height), 0, 0, background);
    // The buttons do nothing, but without this the clicks would go to the window behind
    _ = c.XSelectInput(display, window, c.KeyPressMask | c.KeyReleaseMask | c.ButtonPressMask | c.ButtonReleaseMask |
        c.ExposureMask | c.StructureNotifyMask);
    introduce(display, window, "magnify");
    var protocol = atom(display, "WM_DELETE_WINDOW");
    _ = c.XSetWMProtocols(display, window, &protocol, 1);
    // Also the locale and the name of the computer
    c.XmbSetWMProperties(display, window, title, null, null, 0, null, null, null);
    setAttributes(display, window);
    setTitle(display, window, title);
    return window;
}

/// Tells Window Maker that the title bar has all buttons.
fn setAttributes(display: *c.Display, window: c.Window) void {
    const property = atom(display, "_GNUSTEP_WM_ATTR");
    // The style, the level and more flags. The latter two are 0
    const known = 1 << 0 | 1 << 1 | 1 << 7;
    const titled, const closable, const miniaturizable = .{ 1 << 0, 1 << 1, 1 << 2 };
    var data: [9]c_long = @splat(0);
    data[0] = known;
    data[1] = titled | closable | miniaturizable;
    _ = c.XChangeProperty(display, window, property, property, 32, c.PropModeReplace, @ptrCast(&data), data.len);
}

pub fn setTitle(display: *c.Display, window: c.Window, title: [:0]const u8) void {
    _ = c.XStoreName(display, window, title);
    _ = c.XChangeProperty(display, window, atom(display, "_NET_WM_NAME"), atom(display, "UTF8_STRING"), 8, c.PropModeReplace, title, @intCast(title.len));
}

/// Whether the user wants to close the window.
pub fn isCloseRequest(event: *const c.XEvent) bool {
    if (event.type != c.ClientMessage) return false;
    const message = &event.xclient;
    const display = message.display.?;
    return message.format == 32 and message.message_type == atom(display, "WM_PROTOCOLS") and
        message.data.l[0] == atom(display, "WM_DELETE_WINDOW");
}
