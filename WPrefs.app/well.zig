//! A color that the user can change. A click connects it to the color panel, and the color can be
//! dragged to another one, also in other windows of WPrefs.

const std = @import("std");
const colorpanel = @import("colorpanel.zig");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const render = @import("render");
const ui = @import("ui");
const c = common.c;
const Host = host_zig.Host;
const Rect = render.Rect;

pub const Well = struct {
    host: *Host,
    /// Undefined while it is created.
    widget: *ui.Widget,
    color: render.Color = ui.colors.black,
    /// Without it there is only the color with a thin edge.
    has_border: bool,
    /// Gets what the user chooses in the color panel.
    is_active: bool = false,
    action: ?host_zig.Callback = null,
    /// Where the mouse has pressed it.
    pressed: [2]i32 = .{ 0, 0 },
    icon: ?Icon = null,

    pub fn create(host: *Host, place: Rect, has_border: bool) error{OutOfMemory}!*Well {
        const well = try host.panel.arena.allocator().create(Well);
        well.* = .{ .host = host, .widget = undefined, .has_border = has_border };
        well.widget = try host.panel.addDrawing(place, .{ .context = @ptrCast(well), .paint = paint, .press = press, .drag = drag, .release = release });
        return well;
    }

    /// Nothing can be dragged from it any more.
    pub fn cancel(well: *Well) void {
        if (well.icon) |icon| icon.destroy();
        well.icon = null;
    }

    pub fn setColor(well: *Well, color: render.Color) void {
        well.color = color;
        well.widget.paint();
    }

    pub fn setActive(well: *Well, active: bool) void {
        well.is_active = active;
        well.widget.paint();
    }

    /// The function is called when the user has chosen another color.
    pub fn onChange(well: *Well, context: anytype, comptime function: fn (@TypeOf(context)) void) void {
        well.action = .init(context, function);
    }

    /// The user has chosen this one for it.
    pub fn receive(well: *Well, color: render.Color) void {
        well.setColor(color);
        if (well.action) |action| action.run();
        well.host.update();
    }

    /// The part with the color.
    fn inside(well: *const Well, r: Rect) Rect {
        if (!well.has_border) return r;
        const border: i32 = @intFromFloat(@as(f32, @floatFromInt(@min(r.w, r.h))) * 0.24);
        return .{ .x = r.x + border, .y = r.y + border, .w = r.w - 2 * border, .h = r.h - 2 * border };
    }

    fn of(context: *anyopaque) *Well {
        return @ptrCast(@alignCast(context));
    }

    fn paint(context: *anyopaque, canvas: render.Canvas, place: Rect) void {
        const well = of(context);
        if (well.has_border) {
            if (well.is_active) canvas.fill(place, ui.colors.white);
            ui.drawRelief(canvas, place, .raised);
        }
        const r = well.inside(place);
        ui.drawRelief(canvas, r, .sunken);
        canvas.fill(.{ .x = r.x + 2, .y = r.y + 2, .w = r.w - 4, .h = r.h - 4 }, well.color);
    }

    fn press(context: *anyopaque, _: *ui.Widget, point: ui.Event.Point) void {
        const well = of(context);
        well.pressed = .{ point.x, point.y };
        colorpanel.open(well) catch common.oom();
    }

    // To another one

    /// The mouse has to move that far before.
    const min_distance = 5;

    fn drag(context: *anyopaque, _: *ui.Widget, point: ui.Event.Point) void {
        const well = of(context);
        if (well.icon == null) {
            if (@max(@abs(point.x - well.pressed[0]), @abs(point.y - well.pressed[1])) < min_distance) return;
            well.icon = .create(well);
        }
        well.icon.?.move(well.host.mouse);
    }

    fn release(context: *anyopaque, _: *ui.Widget, _: ui.Event.Point) void {
        const well = of(context);
        const icon = well.icon orelse return;
        const target = wellAt(well.host, well.host.mouse);
        if (target == null) icon.slide(well.corner());
        well.cancel();
        if (target) |other| other.receive(well.color);
    }

    /// Of the part with the color, on the screen.
    fn corner(well: *const Well) [2]i32 {
        const origin = well.host.origin();
        const r = well.inside(well.widget.place);
        return .{ origin[0] + r.x, origin[1] + r.y };
    }
};

/// The one at this place of the screen.
fn wellAt(host: *const Host, place: [2]i32) ?*Well {
    const root = c.XRootWindow(host.display, host.context.screen_number);
    // Windows may disappear meanwhile
    const old_handler = c.XSetErrorHandler(ignoreError);
    defer _ = c.XSetErrorHandler(old_handler);
    var window = root;
    var x: c_int = 0;
    var y: c_int = 0;
    while (true) {
        var child: c.Window = c.None;
        if (c.XTranslateCoordinates(host.display, root, window, place[0], place[1], &x, &y, &child) == 0) return null;
        if (child == c.None) break;
        window = child;
    }
    const other = for (host_zig.hosts.items) |one| {
        if (one.window == window) break one;
    } else return null;
    return for (other.wells.items) |well| {
        if (well.widget.isVisible() and well.widget.place.contains(x, y)) break well;
    } else null;
}

fn ignoreError(_: ?*c.Display, _: [*c]c.XErrorEvent) callconv(.c) c_int {
    return 0;
}

/// Follows the mouse.
const Icon = struct {
    host: *const Host,
    window: c.Window,
    place: [2]i32,
    /// Of the mouse, from the corner.
    offset: [2]i32,
    /// Over something that takes the color.
    is_green: bool = false,
    cursor: c.Cursor,

    const size = 16;

    fn create(well: *const Well) Icon {
        const host = well.host;
        const display = host.display;
        const image = render.Image.create(size, size, .rgb) catch common.oom();
        defer image.release();
        const place: Rect = .{ .x = 0, .y = 0, .w = size, .h = size };
        const canvas: render.Canvas = .init(image);
        canvas.fill(place, ui.colors.black);
        canvas.fill(.{ .x = 1, .y = 1, .w = size - 2, .h = size - 2 }, well.color);

        // The mouse is in the middle, unless a part would be outside of the well
        const corner = well.corner();
        const r = well.inside(well.widget.place);
        var at: [2]i32 = undefined;
        for (&at, host.mouse, corner, [2]i32{ r.w, r.h }) |*one, mouse, start, length| {
            one.* = @max(start, @min(mouse - size / 2, start + length - size));
        }

        const window = host.createWindow(c.XRootWindow(display, host.context.screen_number), .{ .x = at[0], .y = at[1], .w = size, .h = size }, true, 0);
        const pixmap = host.upload(image);
        _ = c.XSetWindowBackgroundPixmap(display, window, pixmap);
        _ = c.XFreePixmap(display, pixmap);
        // What is below it has to be found
        c.XShapeCombineRectangles(display, window, c.ShapeInput, 0, 0, null, 0, c.ShapeSet, c.Unsorted);
        _ = c.XMapRaised(display, window);

        var green = std.mem.zeroes(c.XColor);
        green.red = 0x4500;
        green.green = 0xb000;
        green.blue = 0x4500;
        var white = std.mem.zeroes(c.XColor);
        white.red = 0xffff;
        white.green = 0xffff;
        white.blue = 0xffff;
        const cursor = c.XCreateFontCursor(display, c.XC_left_ptr);
        _ = c.XRecolorCursor(display, cursor, &green, &white);
        return .{ .host = host, .window = window, .place = at, .offset = .{ host.mouse[0] - at[0], host.mouse[1] - at[1] }, .cursor = cursor };
    }

    fn destroy(icon: Icon) void {
        _ = c.XDestroyWindow(icon.host.display, icon.window);
        _ = c.XFreeCursor(icon.host.display, icon.cursor);
    }

    fn move(icon: *Icon, mouse: [2]i32) void {
        const display = icon.host.display;
        icon.place = .{ mouse[0] - icon.offset[0], mouse[1] - icon.offset[1] };
        _ = c.XMoveWindow(display, icon.window, icon.place[0], icon.place[1]);
        const green = wellAt(icon.host, mouse) != null;
        if (green == icon.is_green) return;
        icon.is_green = green;
        const mask = c.ButtonPressMask | c.ButtonReleaseMask | c.PointerMotionMask;
        _ = c.XChangeActivePointerGrab(display, mask, if (green) icon.cursor else c.None, c.CurrentTime);
    }

    /// Back to where it came from.
    fn slide(icon: Icon, to: [2]i32) void {
        const steps = 15;
        for (1..steps + 1) |step| {
            const i: i32 = @intCast(step);
            const x = icon.place[0] + @divTrunc((to[0] - icon.place[0]) * i, steps);
            const y = icon.place[1] + @divTrunc((to[1] - icon.place[1]) * i, steps);
            _ = c.XMoveWindow(icon.host.display, icon.window, x, y);
            _ = c.XFlush(icon.host.display);
            common.sleep(800);
        }
    }
};
