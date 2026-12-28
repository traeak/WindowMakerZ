//! A window with a magnified part of the screen.

const std = @import("std");
const common = @import("../common.zig");
const area = @import("area.zig");
const toplevel = @import("toplevel.zig");
const c = common.c;
const gpa = common.gpa;
const Area = area.Area;

/// What all windows share.
pub const Program = struct {
    display: *c.Display,
    /// Where the pixels come from
    viewed: *c.Display,
    /// In milliseconds
    delay: c_int,
    gc: c.GC,
    colors: Colors,
    windows: std.ArrayList(*Window) = .empty,

    pub fn handle(program: *Program, event: *c.XEvent) void {
        if (event.type == c.MappingNotify) {
            _ = c.XRefreshKeyboardMapping(&event.xmapping);
            return;
        }
        for (program.windows.items) |window| {
            if (window.id == event.xany.window) return window.handle(event);
        }
    }

    fn black(program: *const Program) c_ulong {
        return c.XBlackPixel(program.display, c.XDefaultScreen(program.display));
    }
};

pub const Colors = struct {
    black: c_ulong,
    dark: c_ulong,
    light: c_ulong,
    white: c_ulong,
    horizontal_mark: c_ulong,
    vertical_mark: c_ulong,

    pub fn of(display: *c.Display) Colors {
        return .{
            .black = find(display, 0, 0, 0),
            .dark = find(display, 0x5144, 0x5555, 0x5144),
            .light = find(display, 0xaeba, 0xaaaa, 0xaeba),
            .white = find(display, 0xffff, 0xffff, 0xffff),
            .horizontal_mark = find(display, 0xffff, 0, 0),
            .vertical_mark = find(display, 0, 0xffff, 0),
        };
    }

    /// The nearest one of the screen. That cannot fail with TrueColor.
    fn find(display: *c.Display, red: c_ushort, green: c_ushort, blue: c_ushort) c_ulong {
        var color: c.XColor = .{ .red = red, .green = green, .blue = blue, .flags = c.DoRed | c.DoGreen | c.DoBlue };
        _ = c.XAllocColor(display, c.XDefaultColormap(display, c.XDefaultScreen(display)), &color);
        return color.pixel;
    }
};

pub const Window = struct {
    program: *Program,
    id: c.Window,
    width: c_int,
    height: c_int,
    /// What the window shows, without the border
    pixmap: c.Pixmap,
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
        const self = gpa.create(Window) catch common.oom();
        var text: Title = undefined;
        self.* = .{
            .program = program,
            .id = toplevel.create(program.display, width, height, program.colors.light, title(&text, factor, false)),
            .width = width,
            .height = height,
            .pixmap = undefined,
            .factor = undefined,
            .size = undefined,
            .pixels = undefined,
        };
        self.prepare(factor);
        program.windows.append(gpa, self) catch common.oom();
        _ = c.XMapRaised(program.display, self.id);
        self.timer = c.WMAddTimerHandler(program.delay, onTimer, self);
    }

    /// For the size of the window.
    fn prepare(self: *Window, factor: c_int) void {
        const display = self.program.display;
        const gc = self.program.gc;
        self.factor = factor;
        self.size = .{ .width = area.partsIn(self.width, factor), .height = area.partsIn(self.height, factor) };
        self.pixels = gpa.alloc(c_ulong, @intCast(self.size.width * self.size.height)) catch common.oom();
        self.is_new = true;
        self.pixmap = self.createPixmap();
        // Until the timer comes
        _ = c.XSetForeground(display, gc, self.program.black());
        _ = c.XFillRectangle(display, self.pixmap, gc, 0, 0, @intCast(self.width), @intCast(self.height));
    }

    fn createPixmap(self: *const Window) c.Pixmap {
        const display = self.program.display;
        return c.XCreatePixmap(display, self.id, @intCast(self.width), @intCast(self.height), @intCast(c.XDefaultDepth(display, c.XDefaultScreen(display))));
    }

    fn change(self: *Window, factor: c_int) void {
        gpa.free(self.pixels);
        _ = c.XFreePixmap(self.program.display, self.pixmap);
        self.prepare(factor);
        self.show();
    }

    const Title = [32]u8;

    fn title(text: *Title, factor: c_int, is_frozen: bool) [:0]const u8 {
        const result = if (is_frozen) std.fmt.bufPrintSentinel(text, "[Magnify {d}x]", .{factor}, 0) else std.fmt.bufPrintSentinel(text, "Magnify {d}x", .{factor}, 0);
        return result catch unreachable;
    }

    fn showTitle(self: *Window) void {
        var text: Title = undefined;
        toplevel.setTitle(self.program.display, self.id, title(&text, self.factor, self.frozen_at != null));
    }

    /// The picture with the border, both at once so that nothing flickers.
    fn show(self: *Window) void {
        const display = self.program.display;
        const gc = self.program.gc;
        const whole = self.createPixmap();
        defer _ = c.XFreePixmap(display, whole);
        _ = c.XCopyArea(display, self.pixmap, whole, gc, 0, 0, @intCast(self.width), @intCast(self.height), 0, 0);
        self.drawBorder(whole);
        _ = c.XCopyArea(display, whole, self.id, gc, 0, 0, @intCast(self.width), @intCast(self.height), 0, 0);
    }

    /// As if the picture was lower than the window.
    fn drawBorder(self: *Window, target: c.Drawable) void {
        const colors = &self.program.colors;
        const right = self.width - 1;
        const bottom = self.height - 1;
        self.line(target, colors.dark, 0, 0, right, 0);
        if (self.width > 2) self.line(target, colors.black, 1, 1, right - 2, 1);
        self.line(target, colors.dark, 0, 0, 0, bottom);
        if (self.height > 2) self.line(target, colors.black, 1, 1, 1, bottom - 2);
        self.line(target, colors.white, 0, bottom, right, bottom);
        if (self.width > 2) self.line(target, colors.light, 1, bottom - 1, right - 1, bottom - 1);
        self.line(target, colors.white, right, 0, right, bottom);
        if (self.height > 2) self.line(target, colors.light, right - 1, 1, right - 1, bottom - 1);
    }

    fn line(self: *Window, target: c.Drawable, color: c_ulong, x1: c_int, y1: c_int, x2: c_int, y2: c_int) void {
        _ = c.XSetForeground(self.program.display, self.program.gc, color);
        _ = c.XDrawLine(self.program.display, target, self.program.gc, x1, y1, x2, y2);
    }

    fn handle(self: *Window, event: *c.XEvent) void {
        switch (event.type) {
            c.KeyRelease => self.onKey(&event.xkey),
            c.Expose => if (event.xexpose.count == 0) self.show(),
            c.ConfigureNotify => {
                const new = &event.xconfigure;
                if (new.width == self.width and new.height == self.height) return;
                self.width = new.width;
                self.height = new.height;
                self.change(self.factor);
            },
            c.ClientMessage => if (toplevel.isCloseRequest(event)) self.close(),
            else => {},
        }
    }

    fn onKey(self: *Window, event: *c.XKeyEvent) void {
        var text: [32]u8 = undefined;
        var symbol: c.KeySym = undefined;
        if (c.XLookupString(event, &text, text.len - 1, &symbol, null) <= 0) return;
        switch (text[0]) {
            'n' => open(self.program, self.factor),
            'm' => {
                self.shows_mark = !self.shows_mark;
                self.is_new = true;
            },
            'f', ' ' => {
                self.frozen_at = if (self.frozen_at == null) .{ .x = event.x_root, .y = event.y_root } else null;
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

    /// The last one ends the program.
    fn close(self: *Window) void {
        const program = self.program;
        const windows = &program.windows;
        _ = windows.swapRemove(std.mem.findScalar(*Window, windows.items, self).?);
        if (windows.items.len == 0) {
            c.WMReleaseApplication();
            c.exit(0);
        }
        c.WMDeleteTimerHandler(self.timer);
        _ = c.XDestroyWindow(program.display, self.id);
        _ = c.XFreePixmap(program.display, self.pixmap);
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
        if (is_changed) self.show();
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
        _ = c.XFillRectangles(display, self.pixmap, self.program.gc, squares.items.ptr, @intCast(squares.items.len));
        squares.clearRetainingCapacity();
    }

    /// Around the pixel under the pointer.
    fn drawMark(self: *Window) void {
        const x = @divTrunc(self.size.width, 2);
        const y = @divTrunc(self.size.height, 2);
        var horizontal = [_]c.XRectangle{ self.square(x - 3, y, 2, 1), self.square(x + 2, y, 2, 1) };
        var vertical = [_]c.XRectangle{ self.square(x, y - 3, 1, 2), self.square(x, y + 2, 1, 2) };
        const program = self.program;
        _ = c.XSetForeground(program.display, program.gc, program.colors.horizontal_mark);
        _ = c.XFillRectangles(program.display, self.pixmap, program.gc, &horizontal, horizontal.len);
        _ = c.XSetForeground(program.display, program.gc, program.colors.vertical_mark);
        _ = c.XFillRectangles(program.display, self.pixmap, program.gc, &vertical, vertical.len);
    }
};
