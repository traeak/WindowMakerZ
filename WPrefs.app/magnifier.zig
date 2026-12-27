//! A magnifying glass, with which the user takes a color from anywhere on the screen.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const render = @import("render");
const ui = @import("ui");
const c = common.c;

/// Of the mouse, in the cursor and in the glass.
const hot = 11;
const cursor_size = 32;
/// Of the glass, which is a window in the hole of the cursor.
const size = 24;

/// Waits until the user clicks. Null if it is with another button than the first one, or if something
/// that is called meanwhile sets `cancelled`.
pub fn takeColor(host: *const host_zig.Host, cancelled: *const bool) ?render.Color {
    const display = host.display;
    const root = c.XRootWindow(display, host.context.screen_number);
    const screen = snapshot(host, root) orelse return null;
    defer screen.release();

    var place = pointer(display, root);
    const glass = host.createWindow(root, .{ .x = place[0] - hot, .y = place[1] - hot, .w = size, .h = size }, true, 0);
    defer _ = c.XDestroyWindow(display, glass);
    const shape = c.XCreateBitmapFromData(display, glass, &glass_bits, size, size);
    c.XShapeCombineMask(display, glass, c.ShapeBounding, 0, 0, shape, c.ShapeSet);
    _ = c.XFreePixmap(display, shape);
    show(host, glass, screen, place);
    _ = c.XMapRaised(display, glass);

    const cursor = createCursor(display, root);
    defer _ = c.XFreeCursor(display, cursor);
    const mask = c.PointerMotionMask | c.ButtonPressMask;
    if (c.XGrabPointer(display, glass, c.True, mask, c.GrabModeAsync, c.GrabModeAsync, root, cursor, c.CurrentTime) != c.GrabSuccess) return null;
    defer {
        _ = c.XUngrabPointer(display, c.CurrentTime);
        _ = c.XFlush(display);
    }

    while (!cancelled.*) {
        var event: c.XEvent = undefined;
        c.WMNextEvent(display, &event);
        if (event.type == c.ButtonPress) {
            return if (event.xbutton.button == c.Button1) colorAt(screen, event.xbutton.x_root, event.xbutton.y_root) else null;
        } else if (event.type == c.MotionNotify) {
            // Only the last one
            while (c.XCheckTypedEvent(display, c.MotionNotify, &event) != 0) {}
            place = .{ event.xmotion.x_root, event.xmotion.y_root };
            _ = c.XMoveWindow(display, glass, place[0] - hot, place[1] - hot);
            show(host, glass, screen, place);
        } else if (!host_zig.handleEvent(&event)) {
            _ = c.WMHandleEvent(&event);
        }
    }
    return null;
}

/// The glass must not see itself, so it has a picture of the whole screen.
fn snapshot(host: *const host_zig.Host, root: c.Window) ?*render.Image {
    const display = host.display;
    const number = host.context.screen_number;
    const w: c_uint = @intCast(c.XDisplayWidth(display, number));
    const h: c_uint = @intCast(c.XDisplayHeight(display, number));
    const all: c_ulong = std.math.maxInt(c_ulong);
    const picture: *c.XImage = c.XGetImage(display, root, 0, 0, w, h, all, c.ZPixmap) orelse return null;
    defer _ = picture.f.destroy_image.?(picture);
    return @ptrCast(c.RCreateImageFromXImage(host.context, picture, null));
}

fn colorAt(screen: *const render.Image, x: i32, y: i32) ?render.Color {
    if (x < 0 or y < 0 or x >= screen.width or y >= screen.height) return null;
    const pixel = screen.pixel(@intCast(x), @intCast(y));
    return .{ .red = pixel[0], .green = pixel[1], .blue = pixel[2], .alpha = 255 };
}

/// The pixels around the mouse, each as a square.
fn show(host: *const host_zig.Host, glass: c.Window, screen: *const render.Image, place: [2]i32) void {
    const image = render.Image.create(size, size, .rgb) catch common.oom();
    defer image.release();
    const canvas: render.Canvas = .init(image);
    for (0..5) |j| for (0..5) |i| {
        const column: i32 = @intCast(i);
        const row: i32 = @intCast(j);
        const color = colorAt(screen, place[0] + column - 2, place[1] + row - 2) orelse ui.colors.black;
        // The hot spot is in the middle of the square in the middle
        canvas.fill(.{ .x = 5 * column - 1, .y = 5 * row - 1, .w = 5, .h = 5 }, color);
    };
    const pixmap = host.upload(image);
    _ = c.XSetWindowBackgroundPixmap(host.display, glass, pixmap);
    _ = c.XFreePixmap(host.display, pixmap);
    _ = c.XClearWindow(host.display, glass);
}

fn pointer(display: *c.Display, root: c.Window) [2]c_int {
    var window: c.Window = undefined;
    var place: [2]c_int = .{ 0, 0 };
    var unused: c_int = 0;
    var mask: c_uint = 0;
    _ = c.XQueryPointer(display, root, &window, &window, &place[0], &place[1], &unused, &unused, &mask);
    return place;
}

fn createCursor(display: *c.Display, root: c.Window) c.Cursor {
    const picture = c.XCreateBitmapFromData(display, root, &cursor_bits, cursor_size, cursor_size);
    defer _ = c.XFreePixmap(display, picture);
    const shape = c.XCreateBitmapFromData(display, root, &cursor_shape_bits, cursor_size, cursor_size);
    defer _ = c.XFreePixmap(display, shape);
    var front = std.mem.zeroes(c.XColor);
    var back = std.mem.zeroes(c.XColor);
    back.red = 0xbf00;
    back.green = 0xa000;
    back.blue = 0x5000;
    return c.XCreatePixmapCursor(display, picture, shape, &front, &back, hot, hot);
}

const cursor_bits = [_]u8{
    0x00, 0x7e, 0x00, 0x00, 0xc0, 0x81, 0x03, 0x00, 0x20, 0x00, 0x04, 0x00, 0x10, 0x00, 0x08, 0x00,
    0x08, 0x00, 0x10, 0x00, 0x04, 0x00, 0x20, 0x00, 0x02, 0x00, 0x40, 0x00, 0x02, 0x00, 0x40, 0x00,
    0x02, 0x00, 0x40, 0x00, 0x01, 0x42, 0x80, 0x00, 0x01, 0x24, 0x80, 0x00, 0x01, 0x00, 0x80, 0x00,
    0x01, 0x00, 0x80, 0x00, 0x01, 0x24, 0x80, 0x00, 0x01, 0x42, 0x80, 0x00, 0x02, 0x00, 0x40, 0x00,
    0x02, 0x00, 0x40, 0x00, 0x02, 0x00, 0x40, 0x00, 0x04, 0x00, 0x20, 0x00, 0x08, 0x00, 0x50, 0x00,
    0x10, 0x00, 0x88, 0x00, 0x20, 0x00, 0x5c, 0x01, 0xc0, 0x81, 0x3b, 0x02, 0x00, 0x7e, 0x70, 0x05,
    0x00, 0x00, 0xe0, 0x08, 0x00, 0x00, 0xc0, 0x15, 0x00, 0x00, 0x80, 0x23, 0x00, 0x00, 0x00, 0x57,
    0x00, 0x00, 0x00, 0x8e, 0x00, 0x00, 0x00, 0x5c, 0x00, 0x00, 0x00, 0xb8, 0x00, 0x00, 0x00, 0x70,
};

const cursor_shape_bits = [_]u8{
    0x00, 0x7e, 0x00, 0x00, 0xc0, 0x81, 0x03, 0x00, 0x20, 0x00, 0x04, 0x00, 0x10, 0x00, 0x08, 0x00,
    0x08, 0x00, 0x10, 0x00, 0x04, 0x00, 0x20, 0x00, 0x02, 0x00, 0x40, 0x00, 0x02, 0x00, 0x40, 0x00,
    0x02, 0x00, 0x40, 0x00, 0x01, 0x42, 0x80, 0x00, 0x01, 0x24, 0x80, 0x00, 0x01, 0x00, 0x80, 0x00,
    0x01, 0x00, 0x80, 0x00, 0x01, 0x24, 0x80, 0x00, 0x01, 0x42, 0x80, 0x00, 0x02, 0x00, 0x40, 0x00,
    0x02, 0x00, 0x40, 0x00, 0x02, 0x00, 0x40, 0x00, 0x04, 0x00, 0x20, 0x00, 0x08, 0x00, 0x70, 0x00,
    0x10, 0x00, 0xf8, 0x00, 0x20, 0x00, 0xfc, 0x01, 0xc0, 0x81, 0xfb, 0x03, 0x00, 0x7e, 0xf0, 0x07,
    0x00, 0x00, 0xe0, 0x0f, 0x00, 0x00, 0xc0, 0x1f, 0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x7f,
    0x00, 0x00, 0x00, 0xfe, 0x00, 0x00, 0x00, 0xfc, 0x00, 0x00, 0x00, 0xf8, 0x00, 0x00, 0x00, 0x70,
};

const glass_bits = [_]u8{
    0x00, 0x00, 0x00, 0x00, 0x7e, 0x00, 0xc0, 0xff, 0x03, 0xe0, 0xff, 0x07,
    0xf0, 0xff, 0x0f, 0xf8, 0xff, 0x1f, 0xfc, 0xff, 0x3f, 0xfc, 0xff, 0x3f,
    0xfc, 0xff, 0x3f, 0xfe, 0xff, 0x7f, 0xfe, 0xff, 0x7f, 0xfe, 0xff, 0x7f,
    0xfe, 0xff, 0x7f, 0xfe, 0xff, 0x7f, 0xfe, 0xff, 0x7f, 0xfc, 0xff, 0x3f,
    0xfc, 0xff, 0x3f, 0xfc, 0xff, 0x3f, 0xf8, 0xff, 0x1f, 0xf0, 0xff, 0x0f,
    0xe0, 0xff, 0x07, 0xc0, 0xff, 0x03, 0x00, 0x7e, 0x00, 0x00, 0x00, 0x00,
};
