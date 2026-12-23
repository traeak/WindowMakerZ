//! Shows the position or the size of a window while the user changes it.

const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const fonts = @import("fonts.zig");
const present = @import("x11/present.zig");
const render = @import("render");
const ui = @import("ui");

const background: render.Color = .{ .red = 0x33, .green = 0x66, .blue = 0x99, .alpha = 0xff };

const GeometryView = struct {
    context: *c.RContext,
    window: c.Window,
    image: *render.Image,

    fn show(view: *GeometryView, comptime format: [:0]const u8, args: anytype) void {
        var buffer: [64]u8 = undefined;
        const len = @call(.auto, c.snprintf, .{ &buffer, buffer.len, format.ptr } ++ args);
        const canvas: render.Canvas = .init(view.image);
        const place: render.Rect = .{ .x = 0, .y = 0, .w = view.image.width, .h = view.image.height };
        canvas.fill(place, background);
        canvas.text(font(), 4, 3, buffer[0..@intCast(len)], ui.colors.white);
        ui.drawRelief(canvas, place, .simple);
        present.setBackground(view.context, view.window, view.image);
    }
};

fn font() *render.Font {
    return fonts.system(.normal, 12);
}

export fn WCreateGeometryView(context: *c.RContext) *GeometryView {
    const w = font().width("+0000,  +0000") + 8;
    const h = font().height + 6;
    const view = gpa.create(GeometryView) catch common.oom();
    view.* = .{
        .context = context,
        .window = present.createWindow(context, "geometry", .{ .x = 0, .y = 0, .w = w, .h = h }, 0),
        .image = render.Image.create(@intCast(w), @intCast(h), .rgb) catch common.oom(),
    };
    return view;
}

export fn WSetGeometryViewShownPosition(view: *GeometryView, x: c_int, y: c_int) void {
    view.show("%+5i , %+5i    ", .{ x, y });
}

export fn WSetGeometryViewShownSize(view: *GeometryView, width: c_uint, height: c_uint) void {
    view.show("%+5i x %+5i    ", .{ @as(c_int, @bitCast(width)), @as(c_int, @bitCast(height)) });
}

export fn WGetGeometryViewSize(view: *const GeometryView, width: *c_uint, height: *c_uint) void {
    width.* = @intCast(view.image.width);
    height.* = @intCast(view.image.height);
}

export fn WMoveGeometryView(view: *GeometryView, x: c_int, y: c_int) void {
    _ = c.XMoveWindow(c.dpy, view.window, x, y);
}

export fn WMapGeometryView(view: *GeometryView) void {
    _ = c.XMapRaised(c.dpy, view.window);
}

export fn WUnmapGeometryView(view: *GeometryView) void {
    _ = c.XUnmapWindow(c.dpy, view.window);
}
