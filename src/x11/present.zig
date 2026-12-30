//! Puts images on X windows, and reads them from there. The renderer knows nothing
//! about X, and what draws with it does not need to.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;
const colors = @import("colors.zig");
const display = @import("display.zig");
const global = @import("../global.zig");
const screens = @import("../screen.zig");
const render = @import("render");
const Image = render.Image;

/// What a window shows. The server has a copy, so it can repaint the window
/// without asking.
pub const Picture = struct {
    context: *c.RContext,
    window: c.Window,
    pixmap: c.Pixmap,

    pub fn show(context: *c.RContext, window: c.Window, image: *Image) ?Picture {
        const pixmap = upload(context, image) orelse return null;
        _ = c.XSetWindowBackgroundPixmap(display.dpy, window, pixmap);
        _ = c.XClearWindow(display.dpy, window);
        return .{ .context = context, .window = window, .pixmap = pixmap };
    }

    /// After a part of the image has changed.
    pub fn update(picture: Picture, image: *Image, part: render.Rect) void {
        const r = part.intersect(.{ .x = 0, .y = 0, .w = image.width, .h = image.height });
        if (r.isEmpty()) return;
        const w: c_uint = @intCast(r.w);
        const h: c_uint = @intCast(r.h);
        const copy = c.RGetSubImage(@ptrCast(image), r.x, r.y, w, h) orelse return;
        defer c.RReleaseImage(copy);
        const pixmap = upload(picture.context, @ptrCast(copy)) orelse return;
        defer _ = c.XFreePixmap(display.dpy, pixmap);
        const gc = picture.context.copy_gc;
        _ = c.XSetClipMask(display.dpy, gc, c.None);
        _ = c.XCopyArea(display.dpy, pixmap, picture.pixmap, gc, 0, 0, w, h, r.x, r.y);
        // Setting it again makes the server notice that it is different
        _ = c.XSetWindowBackgroundPixmap(display.dpy, picture.window, picture.pixmap);
        _ = c.XClearArea(display.dpy, picture.window, r.x, r.y, w, h, 0);
    }

    pub fn release(picture: Picture) void {
        // The window would keep the pixmap alive
        _ = c.XSetWindowBackground(display.dpy, picture.window, picture.context.black);
        _ = c.XFreePixmap(display.dpy, picture.pixmap);
    }
};

/// For a window that is always painted as a whole. The server keeps the
/// picture as long as the window shows it.
pub fn setBackground(context: *c.RContext, window: c.Window, image: *Image) void {
    const pixmap = upload(context, image) orelse return;
    _ = c.XSetWindowBackgroundPixmap(display.dpy, window, pixmap);
    _ = c.XFreePixmap(display.dpy, pixmap);
    _ = c.XClearWindow(display.dpy, window);
}

pub fn wShowImage(screen: *const screens.Screen, window: c.Window, image: *c.RImage) void {
    setBackground(screen.rcontext.?, window, @ptrCast(image));
}

/// What there is to see in a part of a window. Null if a part of it is not on the
/// screen.
pub fn wGrabArea(screen: *const screens.Screen, window: c.Window, x: c_int, y: c_int, width: c_int, height: c_int) ?*c.RImage {
    if (width <= 0 or height <= 0) return null;
    const contents: *c.XImage = c.XGetImage(display.dpy, window, x, y, @intCast(width), @intCast(height), c.AllPlanes, c.ZPixmap) orelse return null;
    defer _ = contents.f.destroy_image.?(contents);
    return c.RCreateImageFromXImage(screen.rcontext, contents, null);
}

/// All of a pixmap or window, where the mask has bits if there is one.
pub fn wGrabAll(screen: *const screens.Screen, drawable: c.Drawable, mask: c.Pixmap) ?*c.RImage {
    if (drawable == c.None) return null;
    return c.RCreateImageFromDrawable(screen.rcontext, drawable, mask);
}

/// With only one bit for each pixel.
pub fn wIsBitmap(drawable: c.Drawable) c.Bool {
    var root: c.Window = undefined;
    var x: c_int = undefined;
    var y: c_int = undefined;
    var width: c_uint = undefined;
    var height: c_uint = undefined;
    var border: c_uint = undefined;
    var depth: c_uint = undefined;
    if (c.XGetGeometry(display.dpy, drawable, &root, &x, &y, &width, &height, &border, &depth) == 0) return c.False;
    return @intFromBool(depth == 1);
}

/// The window gets the shape of what is not transparent: where the alpha is above
/// the threshold. Without an image it is a rectangle again.
pub fn setShape(window: c.Window, image: ?*const Image, threshold: u8) void {
    if (!@hasDecl(c, "USE_XSHAPE")) return;
    if (global.xext.shape.supported == 0) return;
    const from = image orelse return c.XShapeCombineMask(display.dpy, window, c.ShapeBounding, 0, 0, c.None, c.ShapeSet);
    const stride = (from.w() + 7) / 8;
    const bits = common.gpa.alloc(u8, stride * from.h()) catch common.oom();
    defer common.gpa.free(bits);
    @memset(bits, 0);
    for (0..from.h()) |y| for (0..from.w()) |x| {
        const pixel = from.pixel(x, y);
        if (pixel.len < 4 or pixel[3] > threshold) bits[y * stride + x / 8] |= @as(u8, 1) << @intCast(x % 8);
    };
    const mask = c.XCreateBitmapFromData(display.dpy, window, bits.ptr, @intCast(from.w()), @intCast(from.h()));
    defer _ = c.XFreePixmap(display.dpy, mask);
    c.XShapeCombineMask(display.dpy, window, c.ShapeBounding, 0, 0, mask, c.ShapeSet);
}

/// A window above all others that nobody manages. It is not visible yet.
pub fn createWindow(context: *c.RContext, name: [*:0]const u8, place: render.Rect, events: c_long) c.Window {
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.override_redirect = c.True;
    attributes.event_mask = events;
    attributes.colormap = context.cmap;
    attributes.background_pixel = context.black;
    attributes.border_pixel = context.black;
    const window = c.XCreateWindow(
        display.dpy,
        c.XRootWindow(display.dpy, context.screen_number),
        place.x,
        place.y,
        @intCast(place.w),
        @intCast(place.h),
        0,
        context.depth,
        c.InputOutput,
        context.visual,
        c.CWOverrideRedirect | c.CWEventMask | c.CWColormap | c.CWBackPixel | c.CWBorderPixel,
        &attributes,
    );
    // Compositors have rules for it
    var class: c.XClassHint = .{ .res_name = @constCast(name), .res_class = @constCast("WindowMaker") };
    _ = c.XSetClassHint(display.dpy, window, &class);
    return window;
}

/// Like above, for what is written in C. Something that comes and goes often, so the
/// server should keep what it covers. It has no size yet, and no events.
pub fn wCreatePopup(screen: *const screens.Screen, border_width: c_int, background: c.RColor) c.Window {
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.save_under = c.True;
    attributes.override_redirect = c.True;
    attributes.colormap = screen.w_colormap;
    attributes.background_pixel = colors.Look.of(screen).pixel(background);
    attributes.border_pixel = 0;
    return c.XCreateWindow(
        display.dpy,
        screen.root_win,
        0,
        0,
        10,
        10,
        @intCast(border_width),
        screen.w_depth,
        c.CopyFromParent,
        screen.w_visual,
        c.CWSaveUnder | c.CWOverrideRedirect | c.CWColormap | c.CWBackPixel | c.CWBorderPixel,
        &attributes,
    );
}

/// Above the others.
pub fn wShowPopup(window: c.Window, x: c_int, y: c_int, width: c_int, height: c_int) void {
    putAt(window, .{ .x = x, .y = y, .w = width, .h = height });
    raise(window);
}

pub fn wMoveWindow(window: c.Window, x: c_int, y: c_int) void {
    _ = c.XMoveWindow(display.dpy, window, x, y);
}

pub fn putAt(window: c.Window, where: render.Rect) void {
    _ = c.XMoveResizeWindow(display.dpy, window, where.x, where.y, @intCast(where.w), @intCast(where.h));
}

/// Shows it above the others.
pub fn raise(window: c.Window) void {
    _ = c.XMapRaised(display.dpy, window);
}

/// Shows it without a change of the order.
pub fn map(window: c.Window) void {
    _ = c.XMapWindow(display.dpy, window);
}

/// A window around this one, which is visible as soon as that one is.
pub fn wrap(screen: *const screens.Screen, window: c.Window, width: c_int, height: c_int) c.Window {
    const outer = c.XCreateSimpleWindow(display.dpy, screen.root_win, 0, 0, @intCast(width), @intCast(height), 0, 0, 0);
    _ = c.XReparentWindow(display.dpy, window, outer, 0, 0);
    map(window);
    return outer;
}

/// Where the window is on its screen.
pub fn origin(context: *const c.RContext, window: c.Window) struct { c_int, c_int } {
    var x: c_int = 0;
    var y: c_int = 0;
    var child: c.Window = c.None;
    _ = c.XTranslateCoordinates(display.dpy, window, c.XRootWindow(display.dpy, context.screen_number), 0, 0, &x, &y, &child);
    return .{ x, y };
}

pub fn screenSize(context: *const c.RContext) struct { c_int, c_int } {
    return .{ c.XDisplayWidth(display.dpy, context.screen_number), c.XDisplayHeight(display.dpy, context.screen_number) };
}

pub fn wHidePopup(window: c.Window) void {
    _ = c.XUnmapWindow(display.dpy, window);
}

pub fn wDestroyPopup(window: c.Window) void {
    _ = c.XDestroyWindow(display.dpy, window);
}

/// Everything has to be painted again after something has covered it.
pub fn wRepaintScreen(screen: *const screens.Screen) void {
    var attributes: c.XSetWindowAttributes = undefined;
    attributes.backing_store = c.NotUseful;
    attributes.save_under = c.False;
    const width: c_uint = @intCast(screen.scr_width);
    const height: c_uint = @intCast(screen.scr_height);
    const mask = c.CWBackingStore | c.CWSaveUnder;
    const window = c.XCreateWindow(display.dpy, screen.root_win, 0, 0, width, height, 0, c.CopyFromParent, c.CopyFromParent, null, mask, &attributes);
    _ = c.XMapRaised(display.dpy, window);
    _ = c.XDestroyWindow(display.dpy, window);
    _ = c.XFlush(display.dpy);
}

/// For windows that disappear under the pointer. We tell it ourselves with an
/// event, so that it holds for those that the server sends in between.
pub fn ignoreFocusEvents(screen: *screens.Screen, ignore: bool) void {
    var event = std.mem.zeroes(c.XEvent);
    event.xclient.type = c.ClientMessage;
    event.xclient.message_type = global.atom.wm.ignore_focus_events;
    event.xclient.format = 32;
    event.xclient.data.l[0] = @intFromBool(ignore);
    _ = c.XSendEvent(display.dpy, screen.info_window, c.True, c.EnterWindowMask, &event);
}

fn upload(context: *c.RContext, image: *Image) ?c.Pixmap {
    var pixmap: c.Pixmap = c.None;
    if (c.RConvertImage(context, @ptrCast(image), &pixmap) == 0) {
        common.warning(@src(), common.tr("error rendering image:%s"), .{c.RMessageForError(c.RErrorCode)});
        return null;
    }
    return pixmap;
}
