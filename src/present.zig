//! Puts images on X windows. The renderer knows nothing about X, and what draws
//! with it does not need to.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const render = @import("render");
const Image = render.Image;

/// What a window shows. The server has a copy, so it can repaint the window
/// without asking.
pub const Picture = struct {
    screen: *c.WScreen,
    window: c.Window,
    pixmap: c.Pixmap,

    pub fn show(screen: *c.WScreen, window: c.Window, image: *Image) ?Picture {
        const pixmap = upload(screen, image) orelse return null;
        _ = c.XSetWindowBackgroundPixmap(c.dpy, window, pixmap);
        _ = c.XClearWindow(c.dpy, window);
        return .{ .screen = screen, .window = window, .pixmap = pixmap };
    }

    /// After a part of the image has changed.
    pub fn update(picture: Picture, image: *Image, part: render.Rect) void {
        const r = part.intersect(.{ .x = 0, .y = 0, .w = image.width, .h = image.height });
        if (r.isEmpty()) return;
        const w: c_uint = @intCast(r.w);
        const h: c_uint = @intCast(r.h);
        const copy = c.RGetSubImage(@ptrCast(image), r.x, r.y, w, h) orelse return;
        defer c.RReleaseImage(copy);
        const pixmap = upload(picture.screen, @ptrCast(copy)) orelse return;
        defer _ = c.XFreePixmap(c.dpy, pixmap);
        const gc = picture.screen.copy_gc;
        _ = c.XSetClipMask(c.dpy, gc, c.None);
        _ = c.XCopyArea(c.dpy, pixmap, picture.pixmap, gc, 0, 0, w, h, r.x, r.y);
        // Setting it again makes the server notice that it is different
        _ = c.XSetWindowBackgroundPixmap(c.dpy, picture.window, picture.pixmap);
        _ = c.XClearArea(c.dpy, picture.window, r.x, r.y, w, h, 0);
    }

    pub fn release(picture: Picture) void {
        // The window would keep the pixmap alive
        _ = c.XSetWindowBackground(c.dpy, picture.window, picture.screen.black_pixel);
        _ = c.XFreePixmap(c.dpy, picture.pixmap);
    }
};

/// For a window that is always painted as a whole. The server keeps the
/// picture as long as the window shows it.
pub fn setBackground(screen: *c.WScreen, window: c.Window, image: *Image) void {
    const pixmap = upload(screen, image) orelse return;
    _ = c.XSetWindowBackgroundPixmap(c.dpy, window, pixmap);
    _ = c.XFreePixmap(c.dpy, pixmap);
    _ = c.XClearWindow(c.dpy, window);
}

/// The window gets the shape of what is not transparent: where the alpha is above
/// the threshold. Without an image it is a rectangle again.
pub fn setShape(window: c.Window, image: ?*const Image, threshold: u8) void {
    if (!@hasDecl(c, "USE_XSHAPE")) return;
    if (c.w_global.xext.shape.supported == 0) return;
    const from = image orelse return c.XShapeCombineMask(c.dpy, window, c.ShapeBounding, 0, 0, c.None, c.ShapeSet);
    const stride = (from.w() + 7) / 8;
    const bits = common.gpa.alloc(u8, stride * from.h()) catch common.oom();
    defer common.gpa.free(bits);
    @memset(bits, 0);
    for (0..from.h()) |y| for (0..from.w()) |x| {
        const pixel = from.pixel(x, y);
        if (pixel.len < 4 or pixel[3] > threshold) bits[y * stride + x / 8] |= @as(u8, 1) << @intCast(x % 8);
    };
    const mask = c.XCreateBitmapFromData(c.dpy, window, bits.ptr, @intCast(from.w()), @intCast(from.h()));
    defer _ = c.XFreePixmap(c.dpy, mask);
    c.XShapeCombineMask(c.dpy, window, c.ShapeBounding, 0, 0, mask, c.ShapeSet);
}

/// A window above all others that nobody manages. It is not visible yet.
pub fn createWindow(screen: *c.WScreen, name: [*:0]const u8, place: render.Rect, events: c_long) c.Window {
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.override_redirect = c.True;
    attributes.event_mask = events;
    attributes.colormap = screen.w_colormap;
    attributes.background_pixel = screen.black_pixel;
    attributes.border_pixel = screen.black_pixel;
    const window = c.XCreateWindow(
        c.dpy,
        screen.root_win,
        place.x,
        place.y,
        @intCast(place.w),
        @intCast(place.h),
        0,
        screen.w_depth,
        c.InputOutput,
        screen.w_visual,
        c.CWOverrideRedirect | c.CWEventMask | c.CWColormap | c.CWBackPixel | c.CWBorderPixel,
        &attributes,
    );
    // Compositors have rules for it
    var class: c.XClassHint = .{ .res_name = @constCast(name), .res_class = c.WMGetApplicationName() };
    _ = c.XSetClassHint(c.dpy, window, &class);
    return window;
}

/// For windows that disappear under the pointer. We tell it ourselves with an
/// event, so that it holds for those that the server sends in between.
pub fn ignoreFocusEvents(screen: *c.WScreen, ignore: bool) void {
    var event = std.mem.zeroes(c.XEvent);
    event.xclient.type = c.ClientMessage;
    event.xclient.message_type = c.w_global.atom.wm.ignore_focus_events;
    event.xclient.format = 32;
    event.xclient.data.l[0] = @intFromBool(ignore);
    _ = c.XSendEvent(c.dpy, screen.info_window, c.True, c.EnterWindowMask, &event);
}

fn upload(screen: *c.WScreen, image: *Image) ?c.Pixmap {
    var pixmap: c.Pixmap = c.None;
    if (c.RConvertImage(screen.rcontext, @ptrCast(image), &pixmap) == 0) {
        common.warning(@src(), common.tr("error rendering image:%s"), .{c.RMessageForError(c.RErrorCode)});
        return null;
    }
    return pixmap;
}
