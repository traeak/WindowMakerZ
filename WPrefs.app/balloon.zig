//! The balloon help: what a widget does, when the mouse rests on it.

const base = @import("base");
const common = @import("common.zig");
const render = @import("render");
const ui = @import("ui");
const Host = @import("host.zig").Host;
const c = common.c;

/// In milliseconds.
const delay = 500;
/// After the mouse has left a widget, the balloon of another one comes at once for this time.
const pause = 150;

var enabled = true;
/// There is only one for all windows. It is created when it is needed.
var window: c.Window = c.None;
var is_visible = false;
var at_once = false;
/// Until the balloon appears.
var timer: ?base.handlers.Id = null;
/// Until the next one has to wait again.
var pause_timer: ?base.handlers.Id = null;

/// What the mouse is on.
var subject: struct {
    host: *const Host,
    /// In the window of the host. It is the one from when the mouse came.
    place: render.Rect,
    text: []const u8,
} = undefined;

pub fn setEnabled(wanted: bool) void {
    enabled = wanted;
    hide();
}

/// The mouse has come to a widget. It has to leave this one before the host or the widget goes away.
pub fn enter(host: *const Host, widget: *const ui.Widget) void {
    if (!enabled) return;
    stop(&timer);
    stop(&pause_timer);
    subject = .{ .host = host, .place = widget.place, .text = widget.hint };
    if (at_once) show() else timer = base.handlers.addTimer(delay, waited, null);
}

pub fn leave() void {
    stop(&timer);
    if (!is_visible) return;
    hide();
    pause_timer = base.handlers.addTimer(pause, pauseEnded, null);
}

fn stop(which: *?base.handlers.Id) void {
    if (which.*) |id| base.handlers.deleteTimer(id);
    which.* = null;
}

fn waited(_: ?*anyopaque) callconv(.c) void {
    timer = null;
    show();
}

fn pauseEnded(_: ?*anyopaque) callconv(.c) void {
    pause_timer = null;
    at_once = false;
}

fn show() void {
    const host = subject.host;
    const display = host.display;
    const number = host.context.screen_number;
    const x, const y = host.origin();
    var object = subject.place;
    object.x += x;
    object.y += y;
    const bubble = ui.Bubble.create(object, c.XDisplayWidth(display, number), host.font, subject.text, .middle) catch common.oom();
    defer bubble.release();

    const place = bubble.place;
    if (window == c.None) window = host.createWindow(c.XRootWindow(display, number), place, true, 0);
    var pixmap: c.Pixmap = c.None;
    var shape: c.Pixmap = c.None;
    if (c.RConvertImageMask(host.context, @ptrCast(bubble.image), &pixmap, &shape, 0) == 0) common.oom();
    _ = c.XSetWindowBackgroundPixmap(display, window, pixmap);
    _ = c.XFreePixmap(display, pixmap);
    c.XShapeCombineMask(display, window, c.ShapeBounding, 0, 0, shape, c.ShapeSet);
    _ = c.XFreePixmap(display, shape);
    _ = c.XMoveResizeWindow(display, window, place.x, place.y, @intCast(place.w), @intCast(place.h));
    _ = c.XMapRaised(display, window);
    _ = c.XFlush(display);
    is_visible = true;
    at_once = true;
}

fn hide() void {
    if (is_visible) _ = c.XUnmapWindow(subject.host.display, window);
    is_visible = false;
}
