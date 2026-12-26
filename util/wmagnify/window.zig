//! A window with a magnified part of the screen.

const std = @import("std");
const common = @import("../common.zig");
const area = @import("area.zig");
const c = common.c;
const gpa = common.gpa;
const Area = area.Area;

/// What all windows share.
pub const Program = struct {
    display: *c.Display,
    /// Where the pixels come from
    viewed: *c.Display,
    screen: *c.WMScreen,
    /// In milliseconds
    delay: c_int,
    gc: c.GC,
    horizontal_mark: *c.WMColor,
    vertical_mark: *c.WMColor,
    windows: usize = 0,

    fn black(program: *const Program) c_ulong {
        return c.XBlackPixel(program.display, c.XDefaultScreen(program.display));
    }
};

pub const Window = struct {
    program: *Program,
    window: *c.WMWindow,
    label: *c.WMLabel,
    pixmap: *c.WMPixmap,
    timer: c.WMHandlerID = null,
    factor: c_int,
    size: area.Size,
    /// The colors that the window shows, row by row
    pixels: []c_ulong,
    /// Then all of them are drawn again
    is_new: bool = true,
    /// If the user stopped it there
    frozen_at: ?Point = null,
    shows_mark: bool = false,

    const Point = struct { x: c_int, y: c_int };

    pub fn open(program: *Program, factor: c_int) void {
        const width = 300;
        const height = 200;
        const window: *c.WMWindow = c.WMCreateWindow(program.screen, "magnify").?;
        c.WMResizeWidget(window, width, height);
        c.WMSetViewNotifySizeChanges(c.WMWidgetView(window), c.True);

        const label: *c.WMLabel = c.WMCreateLabel(window).?;
        c.WMResizeWidget(label, width, height);
        c.WMMoveWidget(label, 0, 0);
        c.WMSetLabelRelief(label, c.WRSunken);
        c.WMSetLabelImagePosition(label, c.WIPImageOnly);

        const self = gpa.create(Window) catch common.oom();
        self.* = .{
            .program = program,
            .window = window,
            .label = label,
            .pixmap = undefined,
            .factor = undefined,
            .size = undefined,
            .pixels = undefined,
        };
        self.prepare(width, height, factor);
        self.showTitle();
        program.windows += 1;

        c.WMCreateEventHandler(c.WMWidgetView(window), c.KeyReleaseMask, onKey, self);
        c.WMAddNotificationObserver(onResize, self, c.WMViewSizeDidChangeNotification, c.WMWidgetView(window));
        c.WMRealizeWidget(window);
        c.WMMapSubwidgets(window);
        c.WMMapWidget(window);
        c.WMSetWindowCloseAction(window, onClose, self);
        self.timer = c.WMAddTimerHandler(program.delay, onTimer, self);
    }

    /// For the size of the window.
    fn prepare(self: *Window, width: c_int, height: c_int, factor: c_int) void {
        self.factor = factor;
        self.size = .{ .width = area.partsIn(width, factor), .height = area.partsIn(height, factor) };
        self.pixels = gpa.alloc(c_ulong, @intCast(self.size.width * self.size.height)) catch common.oom();
        self.is_new = true;
        self.pixmap = c.WMCreatePixmap(self.program.screen, width, height, c.WMScreenDepth(self.program.screen), c.False).?;
        c.WMSetLabelImage(self.label, self.pixmap);
    }

    fn change(self: *Window, factor: c_int) void {
        const size = c.WMGetViewSize(c.WMWidgetView(self.window));
        gpa.free(self.pixels);
        c.WMResizeWidget(self.label, size.width, size.height);
        c.WMReleasePixmap(self.pixmap);
        self.prepare(@intCast(size.width), @intCast(size.height), factor);
    }

    fn showTitle(self: *Window) void {
        var text: [32]u8 = undefined;
        const format = if (self.frozen_at == null) "Magnify %ix" else "[Magnify %ix]";
        _ = c.snprintf(&text, text.len, format, self.factor);
        c.WMSetWindowTitle(self.window, &text);
    }

    fn onKey(event: [*c]c.XEvent, data: ?*anyopaque) callconv(.c) void {
        const self: *Window = @ptrCast(@alignCast(data));
        var text: [32]u8 = undefined;
        var symbol: c.KeySym = undefined;
        if (c.XLookupString(&event.*.xkey, &text, text.len - 1, &symbol, null) <= 0) return;
        switch (text[0]) {
            'n' => open(self.program, self.factor),
            'm' => {
                self.shows_mark = !self.shows_mark;
                self.is_new = true;
            },
            'f', ' ' => {
                self.frozen_at = if (self.frozen_at == null) .{ .x = event.*.xkey.x_root, .y = event.*.xkey.y_root } else null;
                self.is_new = true;
                self.showTitle();
            },
            '1'...'9' => |digit| {
                self.change(digit - '0');
                self.showTitle();
            },
            else => {},
        }
    }

    fn onResize(data: ?*anyopaque, _: ?*c.WMNotification) callconv(.c) void {
        const self: *Window = @ptrCast(@alignCast(data));
        self.change(self.factor);
    }

    /// The last one ends the program.
    fn onClose(_: ?*c.WMWidget, data: ?*anyopaque) callconv(.c) void {
        const self: *Window = @ptrCast(@alignCast(data));
        self.program.windows -= 1;
        if (self.program.windows == 0) {
            c.WMReleaseApplication();
            c.exit(0);
        }
        c.WMDeleteTimerHandler(self.timer);
        // A new window can get the address of this one
        c.WMRemoveNotificationObserver(self);
        c.WMDestroyWidget(self.window);
        c.WMReleasePixmap(self.pixmap);
        gpa.free(self.pixels);
        gpa.destroy(self);
    }

    fn onTimer(data: ?*anyopaque) callconv(.c) void {
        const self: *Window = @ptrCast(@alignCast(data));
        self.update(self.frozen_at orelse pointer(self.program.display));
        self.timer = c.WMAddTimerHandler(self.program.delay, onTimer, self);
    }

    fn pointer(display: *c.Display) Point {
        var at: Point = undefined;
        var window: c.Window = undefined;
        var unused: c_int = undefined;
        var buttons: c_uint = undefined;
        _ = c.XQueryPointer(display, c.XDefaultRootWindow(display), &window, &window, &at.x, &at.y, &unused, &unused, &buttons);
        return at;
    }

    fn update(self: *Window, center: Point) void {
        const viewed = self.program.viewed;
        const number = c.XDefaultScreen(viewed);
        const part = Area.around(center.x, center.y, self.size, .{
            .width = c.XDisplayWidth(viewed, number),
            .height = c.XDisplayHeight(viewed, number),
        });
        const image: ?*c.XImage = if (part) |p| c.XGetImage(
            viewed,
            c.XRootWindow(viewed, number),
            p.x,
            p.y,
            @intCast(p.size.width),
            @intCast(p.size.height),
            ~@as(c_ulong, 0),
            c.ZPixmap,
        ) else null;
        defer if (image) |i| {
            _ = i.f.destroy_image.?(i);
        };

        const is_changed = self.draw(image, part);
        if (self.shows_mark and self.frozen_at == null) self.drawMark();
        if (is_changed) c.WMRedisplayWidget(self.label);
        self.is_new = false;
    }

    /// Only what is different now. Neighbors often have the same color, so they are drawn
    /// together. Returns whether there was anything to draw.
    fn draw(self: *Window, image: ?*c.XImage, part: ?Area) bool {
        const black = self.program.black();
        var squares: std.ArrayList(c.XRectangle) = .empty;
        defer squares.deinit(gpa);
        var color: c_ulong = black;
        var is_changed = false;
        var i: usize = 0;
        var y: c_int = 0;
        while (y < self.size.height) : (y += 1) {
            var x: c_int = 0;
            while (x < self.size.width) : (x += 1) {
                defer i += 1;
                const pixel = if (image) |from| pixelAt(from, x - part.?.left, y - part.?.top) orelse black else black;
                if (!self.is_new and self.pixels[i] == pixel) continue;
                self.pixels[i] = pixel;
                is_changed = true;
                if (pixel != color) self.fill(color, &squares);
                color = pixel;
                squares.append(gpa, self.square(x, y, 1, 1)) catch common.oom();
            }
        }
        self.fill(color, &squares);
        return is_changed;
    }

    fn pixelAt(image: *c.XImage, x: c_int, y: c_int) ?c_ulong {
        if (x < 0 or y < 0 or x >= image.width or y >= image.height) return null;
        return image.f.get_pixel.?(image, x, y);
    }

    /// Of so many magnified pixels.
    fn square(self: *const Window, x: c_int, y: c_int, width: c_int, height: c_int) c.XRectangle {
        return .{
            .x = @truncate(x * self.factor),
            .y = @truncate(y * self.factor),
            .width = @intCast(width * self.factor),
            .height = @intCast(height * self.factor),
        };
    }

    fn fill(self: *Window, color: c_ulong, squares: *std.ArrayList(c.XRectangle)) void {
        if (squares.items.len == 0) return;
        const display = self.program.display;
        _ = c.XSetForeground(display, self.program.gc, color);
        _ = c.XFillRectangles(display, c.WMGetPixmapXID(self.pixmap), self.program.gc, squares.items.ptr, @intCast(squares.items.len));
        squares.clearRetainingCapacity();
    }

    /// Around the pixel under the pointer.
    fn drawMark(self: *Window) void {
        const x = @divTrunc(self.size.width, 2);
        const y = @divTrunc(self.size.height, 2);
        var horizontal = [_]c.XRectangle{ self.square(x - 3, y, 2, 1), self.square(x + 2, y, 2, 1) };
        var vertical = [_]c.XRectangle{ self.square(x, y - 3, 1, 2), self.square(x, y + 2, 1, 2) };
        const program = self.program;
        const drawable = c.WMGetPixmapXID(self.pixmap);
        _ = c.XFillRectangles(program.display, drawable, c.WMColorGC(program.horizontal_mark), &horizontal, horizontal.len);
        _ = c.XFillRectangles(program.display, drawable, c.WMColorGC(program.vertical_mark), &vertical, vertical.len);
    }
};
