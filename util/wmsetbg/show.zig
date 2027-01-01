//! Puts a background on the root window, and tells other programs about it.

const std = @import("std");
const common = @import("../common.zig");
const Texture = @import("texture.zig").Texture;
const View = @import("view.zig").View;
const c = common.c;

pub fn show(view: *const View, texture: *const Texture) void {
    const display = view.display;
    if (texture.color) |color| {
        _ = c.XSetWindowBackground(display, view.root, color);
    } else _ = c.XSetWindowBackgroundPixmap(display, view.root, texture.pixmap);
    _ = c.XClearWindow(display, view.root);
    _ = c.XSync(display, c.False);
    announce(view, copy(view, texture));
}

/// One for each monitor. A monitor without one is black.
pub fn showSeveral(view: *const View, textures: []const ?*const Texture) void {
    const display = view.display;
    const all = view.newPixmap(view.width, view.height);
    defer _ = c.XFreePixmap(display, all);
    view.fill(all, c.XBlackPixel(display, view.number), view.width, view.height);

    // Each part is as if the background was on the whole screen
    const gc = c.XCreateGC(display, view.root, 0, null);
    defer _ = c.XFreeGC(display, gc);
    _ = c.XSetFillStyle(display, gc, c.FillTiled);
    for (view.monitors, textures) |monitor, maybe| {
        const texture = maybe orelse continue;
        _ = c.XSetTile(display, gc, texture.pixmap);
        _ = c.XFillRectangle(display, all, gc, monitor.x, monitor.y, @intCast(monitor.width), @intCast(monitor.height));
    }
    show(view, &.{ .text = "", .pixmap = all, .width = view.width, .height = view.height });
}

/// As large as the screen, because compositors such as picom show it only once. It is made of
/// whole tiles, so that it still fits if somebody repeats it.
/// It stays when we end. Only the connection that made it stays with it, so that all the rest
/// that we have is freed.
fn copy(view: *const View, texture: *const Texture) c.Pixmap {
    const display = c.XOpenDisplay(view.options.display) orelse {
        common.warning(@src(), "could not open display to update background image information", .{});
        return c.None;
    };
    const width = wholeTiles(texture.width, view.width);
    const height = wholeTiles(texture.height, view.height);
    const pixmap = c.XCreatePixmap(display, view.root, width, height, view.depth);
    const gc = c.XDefaultGC(display, view.number);
    _ = c.XSetTile(display, gc, texture.pixmap);
    _ = c.XSetFillStyle(display, gc, c.FillTiled);
    _ = c.XFillRectangle(display, pixmap, gc, 0, 0, width, height);
    _ = c.XSync(display, c.False);
    _ = c.XSetCloseDownMode(display, c.RetainPermanent);
    _ = c.XCloseDisplay(display);
    return pixmap;
}

/// What is at least as long as the screen.
fn wholeTiles(tile: c_int, screen: c_int) c_uint {
    const length: c_uint = @intCast(tile);
    return length * (std.math.divCeil(c_uint, @intCast(screen), length) catch unreachable);
}

/// Transparent programs look at these properties.
fn announce(view: *const View, pixmap: c.Pixmap) void {
    const display = view.display;
    const root = c.XInternAtom(display, "_XROOTPMAP_ID", c.False);
    const eset = c.XInternAtom(display, "ESETROOT_PMAP_ID", c.False);

    _ = c.XGrabServer(display);
    // Free the previous one only when both properties have the same: that marks what a program
    // like us has left behind. A single _XROOTPMAP_ID may come from a program that took its
    // pixmap with it. Its number can already belong to a program that runs, even to us, and
    // that would lose its connection.
    const previous = pixmapIn(view, eset);
    if (previous != c.None and pixmapIn(view, root) == previous) {
        _ = c.XSetErrorHandler(ignoreError);
        _ = c.XKillClient(display, previous);
        _ = c.XSync(display, c.False);
        _ = c.XSetErrorHandler(null);
    }

    for ([_]c.Atom{ root, eset }) |property| {
        if (pixmap == c.None) {
            _ = c.XDeleteProperty(display, view.root, property);
        } else _ = c.XChangeProperty(display, view.root, property, c.XA_PIXMAP, 32, c.PropModeReplace, std.mem.asBytes(&pixmap), 1);
    }
    _ = c.XUngrabServer(display);
    // We may end now, and then the X server may drop what it has not read
    _ = c.XSync(display, c.False);
}

fn ignoreError(_: ?*c.Display, _: ?*c.XErrorEvent) callconv(.c) c_int {
    return 0;
}

fn pixmapIn(view: *const View, property: c.Atom) c.Pixmap {
    var kind: c.Atom = undefined;
    var format: c_int = undefined;
    var length: c_ulong = undefined;
    var rest: c_ulong = undefined;
    var data: ?[*]u8 = null;
    if (c.XGetWindowProperty(view.display, view.root, property, 0, 1, c.False, c.AnyPropertyType, &kind, &format, &length, &rest, &data) != c.Success) return c.None;
    const bytes = data orelse return c.None;
    defer _ = c.XFree(bytes);
    if (kind != c.XA_PIXMAP or format != 32 or length != 1) return c.None;
    return std.mem.bytesToValue(c.Pixmap, bytes[0..@sizeOf(c.Pixmap)]);
}

test wholeTiles {
    try std.testing.expectEqual(1600, wholeTiles(8, 1600));
    try std.testing.expectEqual(928, wholeTiles(32, 900));
    try std.testing.expectEqual(2000, wholeTiles(2000, 1600));
}
