//! The parts of wrlib that talk to the X server: what kind of screen it has,
//! and images to and from pixmaps and windows.

const std = @import("std");
const c = @import("x11_c");
const common = @import("common.zig");
const image_zig = @import("image.zig");
const pixels = @import("pixels.zig");
const Image = image_zig.Image;
const Color = image_zig.Color;
const gpa = common.gpa;

const Error = error{ OutOfMemory, X };

fn failed(e: Error) void {
    common.RErrorCode = switch (e) {
        error.OutOfMemory => .no_memory,
        error.X => .x_error,
    };
}

pub const Context = c.RContext;

// The context

export fn RCreateContext(dpy: *c.Display, screen: c_int, attributes: ?*const c.RContextAttributes) ?*c.RContext {
    return create(dpy, screen, attributes) catch |e| {
        common.RErrorCode = switch (e) {
            error.OutOfMemory => .no_memory,
            error.BadVisualId => .bad_visual_id,
            error.NoTrueColor => .no_true_color,
        };
        return null;
    };
}

fn create(dpy: *c.Display, screen: c_int, attributes: ?*const c.RContextAttributes) !*c.RContext {
    const attribs = try gpa.create(c.RContextAttributes);
    errdefer gpa.destroy(attribs);
    attribs.* = if (attributes) |a| a.* else .{ .flags = c.RC_RenderMode, .render_mode = c.RDitheredRendering };
    readGamma(attribs, screen);

    const context = try gpa.create(c.RContext);
    errdefer gpa.destroy(context);
    context.* = std.mem.zeroes(c.RContext);
    context.dpy = dpy;
    context.screen_number = screen;
    context.attribs = attribs;

    if (attribs.flags & c.RC_VisualID != 0) {
        var wanted: c.XVisualInfo = undefined;
        wanted.screen = screen;
        wanted.visualid = attribs.visualid;
        var count: c_int = 0;
        const found = c.XGetVisualInfo(dpy, c.VisualIDMask | c.VisualScreenMask, &wanted, &count);
        const info: *c.XVisualInfo = found orelse return error.BadVisualId;
        defer _ = c.XFree(found);
        if (info.visual == c.XDefaultVisual(dpy, screen)) {
            attribs.flags |= c.RC_DefaultVisual;
        } else {
            if (info.class != c.TrueColor) return error.NoTrueColor;
            use(context, info);
        }
    }
    if (context.visual == null and (attribs.flags & c.RC_DefaultVisual != 0 or !useBest(context))) {
        const visual: *c.Visual = c.XDefaultVisual(dpy, screen);
        if (visual.class != c.TrueColor) return error.NoTrueColor;
        context.visual = visual;
        context.depth = c.XDefaultDepth(dpy, screen);
        context.cmap = c.XDefaultColormap(dpy, screen);
        context.drawable = c.XRootWindow(dpy, screen);
        context.black = c.XBlackPixel(dpy, screen);
        context.white = c.XWhitePixel(dpy, screen);
    }

    var values = std.mem.zeroes(c.XGCValues);
    values.function = c.GXcopy;
    values.graphics_exposures = c.False;
    context.copy_gc = c.XCreateGC(dpy, context.drawable, c.GCFunction | c.GCGraphicsExposures, &values);

    const visual: *const c.Visual = context.visual;
    context.red_offset = @ctz(visual.red_mask);
    context.green_offset = @ctz(visual.green_mask);
    context.blue_offset = @ctz(visual.blue_mask);
    // It has all colors then
    if (context.depth >= 24) attribs.render_mode = c.RBestMatchRendering;
    return context;
}

export fn RDestroyContext(context: ?*c.RContext) void {
    const old = context orelse return;
    _ = c.XFreeGC(old.dpy, old.copy_gc);
    const flags = old.attribs.*.flags;
    if (flags & c.RC_VisualID != 0 and flags & c.RC_DefaultVisual == 0) _ = c.XDestroyWindow(old.dpy, old.drawable);
    gpa.destroy(@as(*c.RContextAttributes, old.attribs));
    gpa.destroy(old);
}

/// Three numbers, for all screens or for one.
fn readGamma(attribs: *c.RContextAttributes, screen: c_int) void {
    const name = "WRASTER_GAMMA";
    var buffer: [name.len + 16]u8 = undefined;
    const of_screen = std.fmt.bufPrintSentinel(&buffer, name ++ "{d}", .{screen}, 0) catch unreachable;
    const value = std.c.getenv(of_screen) orelse std.c.getenv(name) orelse return;

    var gamma: [3]f32 = undefined;
    var parts = std.mem.splitScalar(u8, std.mem.span(value), '/');
    const valid = for (&gamma) |*g| {
        g.* = std.fmt.parseFloat(f32, std.mem.trim(u8, parts.next() orelse break false, " \t")) catch break false;
        if (!(g.* > 0)) break false;
    } else parts.next() == null;
    if (!valid) return common.message("wrlib: invalid value \"%s\" for %s\n", .{ value, @as([*:0]const u8, name) });

    attribs.flags |= c.RC_GammaCorrection;
    attribs.rgamma, attribs.ggamma, attribs.bgamma = gamma;
}

/// One with 24 bits, or else with more.
fn useBest(context: *c.RContext) bool {
    var wanted: c.XVisualInfo = undefined;
    wanted.class = c.TrueColor;
    wanted.screen = context.screen_number;
    var count: c_int = 0;
    const found = c.XGetVisualInfo(context.dpy, c.VisualClassMask | c.VisualScreenMask, &wanted, &count) orelse return false;
    defer _ = c.XFree(found);
    var best: ?*const c.XVisualInfo = null;
    for (found[0..@intCast(count)]) |*info| {
        if (info.depth == 24) {
            best = info;
            break;
        }
        if (info.depth > 24) best = info;
    }
    use(context, best orelse return false);
    return true;
}

/// Pixmaps need a window or pixmap with the same depth to be created, so there is one
/// that nobody sees.
fn use(context: *c.RContext, info: *const c.XVisualInfo) void {
    context.visual = info.visual;
    context.depth = info.depth;
    useColormap(context);
    var attributes = std.mem.zeroes(c.XSetWindowAttributes);
    attributes.colormap = context.cmap;
    attributes.override_redirect = c.True;
    const mask = c.CWBorderPixel | c.CWColormap | c.CWOverrideRedirect | c.CWBackPixel;
    const root = c.XRootWindow(context.dpy, context.screen_number);
    context.drawable = c.XCreateWindow(context.dpy, root, 1, 1, 1, 1, 0, context.depth, c.CopyFromParent, context.visual, mask, &attributes);
}

/// The one that programs should share, if there is one.
fn useColormap(context: *c.RContext) void {
    const root = c.XRootWindow(context.dpy, context.screen_number);
    const visual: *const c.Visual = context.visual;
    var maps: ?[*]c.XStandardColormap = null;
    var count: c_int = 0;
    if (c.XGetRGBColormaps(context.dpy, root, &maps, &count, c.XA_RGB_DEFAULT_MAP) != 0) {
        defer _ = c.XFree(maps);
        for (maps.?[0..@intCast(count)]) |map| {
            if (map.visualid != visual.visualid or map.colormap == c.None) continue;
            context.cmap = map.colormap;
            return;
        }
    }
    context.cmap = c.XCreateColormap(context.dpy, root, context.visual, c.AllocNone);
    context.black = allocate(context, 0);
    context.white = allocate(context, 0xffff);
}

fn allocate(context: *c.RContext, gray: c_ushort) c_ulong {
    var color = std.mem.zeroes(c.XColor);
    color.red = gray;
    color.green = gray;
    color.blue = gray;
    _ = c.XAllocColor(context.dpy, context.cmap, &color);
    return color.pixel;
}

/// What the user told about the screen.
pub fn screenGamma(context: *const Context) ?f64 {
    const attribs: *const c.RContextAttributes = context.attribs;
    if (attribs.flags & c.RC_GammaCorrection == 0 or context.depth == 8) return null;
    return (attribs.rgamma + attribs.ggamma + attribs.bgamma) / 3;
}

// Colors and images

fn layoutOf(context: *const c.RContext) pixels.Layout {
    const visual: *const c.Visual = context.visual;
    return .{ .of(visual.red_mask), .of(visual.green_mask), .of(visual.blue_mask) };
}

export fn RGetClosestXColor(context: *const c.RContext, color: *const Color, result: *c.XColor) c.Bool {
    result.pixel = pixels.pixelOf(layoutOf(context), color.rgb());
    result.red = @as(c_ushort, color.red) << 8;
    result.green = @as(c_ushort, color.green) << 8;
    result.blue = @as(c_ushort, color.blue) << 8;
    result.flags = c.DoRed | c.DoGreen | c.DoBlue;
    return c.True;
}

/// The pixels of an XImage. Xlib has functions for all formats, but calling one for each
/// pixel is slow.
const Raster = struct {
    x_image: *c.XImage,
    data: [*]u8,
    stride: usize,
    format: Format,

    const Format = enum { u16, u32, other };

    fn of(x_image: *c.XImage) Raster {
        const order: std.builtin.Endian = if (x_image.byte_order == c.LSBFirst) .little else .big;
        const direct = x_image.format == c.ZPixmap and x_image.xoffset == 0 and order == @import("builtin").cpu.arch.endian();
        return .{
            .x_image = x_image,
            .data = @ptrCast(x_image.data),
            .stride = @intCast(x_image.bytes_per_line),
            .format = if (!direct) .other else switch (x_image.bits_per_pixel) {
                16 => .u16,
                32 => .u32,
                else => .other,
            },
        };
    }

    /// The format is known at compile time, so that it is not looked at for each pixel.
    inline fn get(raster: Raster, comptime format: Format, x: usize, y: usize) c_ulong {
        const row = raster.data + y * raster.stride;
        return switch (format) {
            .u16 => std.mem.readInt(u16, (row + x * 2)[0..2], .native),
            .u32 => std.mem.readInt(u32, (row + x * 4)[0..4], .native),
            .other => raster.x_image.f.get_pixel.?(raster.x_image, @intCast(x), @intCast(y)),
        };
    }

    fn Writer(comptime format: Format) type {
        return struct {
            raster: Raster,

            pub inline fn put(writer: @This(), x: usize, y: usize, pixel: c_ulong) void {
                const raster = writer.raster;
                const row = raster.data + y * raster.stride;
                switch (format) {
                    .u16 => std.mem.writeInt(u16, (row + x * 2)[0..2], @truncate(pixel), .native),
                    .u32 => std.mem.writeInt(u32, (row + x * 4)[0..4], @truncate(pixel), .native),
                    .other => _ = raster.x_image.f.put_pixel.?(raster.x_image, @intCast(x), @intCast(y), pixel),
                }
            }
        };
    }
};

/// An image in the form that the server wants.
const Contents = struct {
    x_image: *c.XImage,
    data: []u8,

    fn init(context: *const c.RContext, depth: c_int, image: *const Image) Error!Contents {
        const x_image: *c.XImage = c.XCreateImage(context.dpy, context.visual, @intCast(depth), c.ZPixmap, 0, null, @intCast(image.width), @intCast(image.height), 8, 0) orelse
            return error.X;
        errdefer _ = x_image.f.destroy_image.?(x_image);
        const data = try gpa.alloc(u8, @as(usize, @intCast(x_image.bytes_per_line)) * image.h());
        x_image.data = data.ptr;
        return .{ .x_image = x_image, .data = data };
    }

    fn deinit(contents: Contents) void {
        // Xlib would free it too
        contents.x_image.data = null;
        _ = contents.x_image.f.destroy_image.?(contents.x_image);
        gpa.free(contents.data);
    }

    fn send(contents: Contents, context: *const c.RContext, drawable: c.Drawable, gc: c.GC) void {
        const x_image = contents.x_image;
        _ = c.XPutImage(context.dpy, drawable, gc, x_image, 0, 0, 0, 0, @intCast(x_image.width), @intCast(x_image.height));
        _ = c.XFlush(context.dpy);
    }
};

export fn RConvertImage(context: *c.RContext, image: *const Image, pixmap: *c.Pixmap) c.Bool {
    pixmap.* = upload(context, image) catch |e| {
        failed(e);
        return c.False;
    };
    return c.True;
}

fn upload(context: *c.RContext, image: *const Image) Error!c.Pixmap {
    const contents: Contents = try .init(context, context.depth, image);
    defer contents.deinit();
    const raster: Raster = .of(contents.x_image);
    const layout = layoutOf(context);
    switch (raster.format) {
        inline else => |format| {
            const writer: Raster.Writer(format) = .{ .raster = raster };
            if (context.attribs.*.render_mode == c.RBestMatchRendering) {
                pixels.match(image, layout, writer);
            } else try pixels.dither(gpa, image, layout, writer);
        },
    }

    const pixmap = c.XCreatePixmap(context.dpy, context.drawable, @intCast(image.width), @intCast(image.height), @intCast(context.depth));
    contents.send(context, pixmap, context.copy_gc);
    return pixmap;
}

/// The mask has bits where the alpha channel is greater than the threshold. It is
/// None if the image has no alpha channel.
export fn RConvertImageMask(context: *c.RContext, image: *const Image, pixmap: *c.Pixmap, mask: *c.Pixmap, threshold: c_int) c.Bool {
    if (RConvertImage(context, image, pixmap) == 0) return c.False;
    if (image.format == .rgb) {
        mask.* = c.None;
        return c.True;
    }
    mask.* = uploadMask(context, image, threshold) catch |e| {
        failed(e);
        return c.False;
    };
    return c.True;
}

fn uploadMask(context: *c.RContext, image: *const Image, threshold: c_int) Error!c.Pixmap {
    const contents: Contents = try .init(context, 1, image);
    defer contents.deinit();
    const writer: Raster.Writer(.other) = .{ .raster = .of(contents.x_image) };
    for (0..image.h()) |y| {
        for (0..image.w()) |x| writer.put(x, y, @intFromBool(image.pixel(x, y)[3] > threshold));
    }

    const mask = c.XCreatePixmap(context.dpy, context.drawable, @intCast(image.width), @intCast(image.height), 1);
    var values = std.mem.zeroes(c.XGCValues);
    values.foreground = context.black;
    values.background = context.white;
    values.graphics_exposures = c.False;
    const gc = c.XCreateGC(context.dpy, mask, c.GCForeground | c.GCBackground | c.GCGraphicsExposures, &values);
    defer _ = c.XFreeGC(context.dpy, gc);
    contents.send(context, mask, gc);
    return mask;
}

/// Transparent where the mask has no bits, if there is one, and where it ends before
/// the image.
export fn RCreateImageFromXImage(context: *const c.RContext, source: *c.XImage, mask: ?*c.XImage) ?*Image {
    const image = Image.create(@intCast(source.width), @intCast(source.height), if (mask != null) .rgba else .rgb) catch
        return common.failed(.no_memory);
    const from: Raster = .of(source);
    const parts: pixels.Parts = .of(masksOf(context, source));
    const n = image.channels();
    switch (from.format) {
        inline else => |format| for (0..image.h()) |y| {
            const row = image.row(y);
            for (0..image.w()) |x| {
                const pixel = from.get(format, x, y);
                row[x * n ..][0..3].* = if (source.depth != 1)
                    parts.colorOf(pixel)
                else if (pixel != 0) @splat(0) else @splat(0xff);
            }
        },
    }
    if (mask) |m| readMask(image, .of(m));
    return image;
}

fn readMask(image: *Image, mask: Raster) void {
    for (0..image.h()) |y| {
        const row = image.row(y);
        for (0..image.w()) |x| {
            const visible = x < mask.x_image.width and y < mask.x_image.height and mask.get(.other, x, y) != 0;
            row[x * 4 + 3] = if (visible) 0xff else 0;
        }
    }
}

/// Only windows have a visual that says where the colors are.
fn masksOf(context: *const c.RContext, source: *const c.XImage) [3]c_ulong {
    if (context.depth == source.depth) {
        const visual: *const c.Visual = context.visual;
        return .{ visual.red_mask, visual.green_mask, visual.blue_mask };
    }
    const masks: [3]c_ulong = .{ source.red_mask, source.green_mask, source.blue_mask };
    if (source.depth >= 24 and std.mem.allEqual(c_ulong, &masks, 0)) return .{ 0xff0000, 0xff00, 0xff };
    return masks;
}

export fn RCreateImageFromDrawable(context: *const c.RContext, drawable: c.Drawable, mask: c.Pixmap) ?*Image {
    const width, const height = sizeOf(context, drawable) orelse {
        common.message("wrlib: invalid window or pixmap passed to RCreateImageFromDrawable\n", .{});
        return null;
    };
    const contents = download(context, drawable, width, height) orelse return common.failed(.x_error);
    defer _ = contents.f.destroy_image.?(contents);

    const mask_contents = if (mask == c.None) null else if (sizeOf(context, mask)) |size|
        download(context, mask, size[0], size[1])
    else
        null;
    defer if (mask_contents) |m| {
        _ = m.f.destroy_image.?(m);
    };
    return RCreateImageFromXImage(context, contents, mask_contents);
}

fn sizeOf(context: *const c.RContext, drawable: c.Drawable) ?struct { c_uint, c_uint } {
    var root: c.Window = undefined;
    var x: c_int = undefined;
    var y: c_int = undefined;
    var width: c_uint = undefined;
    var height: c_uint = undefined;
    var border: c_uint = undefined;
    var depth: c_uint = undefined;
    if (c.XGetGeometry(context.dpy, drawable, &root, &x, &y, &width, &height, &border, &depth) == 0) return null;
    return .{ width, height };
}

fn download(context: *const c.RContext, drawable: c.Drawable, width: c_uint, height: c_uint) ?*c.XImage {
    return c.XGetImage(context.dpy, drawable, 0, 0, width, height, c.AllPlanes, c.ZPixmap);
}
