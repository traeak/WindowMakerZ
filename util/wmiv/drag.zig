//! Drags the shown file to another program.

const std = @import("std");
const common = @import("../common.zig");
const uri = @import("uri.zig");
const xdnd = @import("xdnd.zig");
const Protocol = xdnd.Protocol;
const c = common.c;
const gpa = common.gpa;

const io = std.Io.Threaded.global_single_threaded.io();

/// The pointer has to move that far in addition to what the caller wants.
const threshold = 4;

pub const Drag = struct {
    protocol: Protocol,
    cursor: c.Cursor = c.None,
    /// Programs may ask for it later, when we already show another one
    path: ?[]const u8 = null,

    /// While the button is down. redraw(context) is called when a part of the window was covered.
    pub fn run(drag: *Drag, path: []const u8, context: anytype, redraw: fn (@TypeOf(context)) void) void {
        const protocol = drag.protocol;
        const display = protocol.display;
        if (drag.path) |old| gpa.free(old);
        drag.path = gpa.dupe(u8, path) catch common.oom();
        if (!movesFar(display)) return;

        if (drag.cursor == c.None) drag.cursor = createCursor(display);
        const mask = c.ButtonMotionMask | c.PointerMotionMask | c.ButtonPressMask | c.ButtonReleaseMask;
        _ = c.XGrabPointer(display, c.XDefaultRootWindow(display), c.False, mask, c.GrabModeAsync, c.GrabModeAsync, c.None, drag.cursor, c.CurrentTime);

        var target: Target = .{ .protocol = protocol };
        var event: c.XEvent = undefined;
        while (true) {
            _ = c.XNextEvent(display, &event);
            switch (event.type) {
                c.MotionNotify => target.onMotion(&event.xmotion),
                c.ClientMessage => target.onMessage(&event.xclient),
                c.SelectionRequest => _ = drag.answer(&event.xselectionrequest),
                c.Expose => if (event.xexpose.count == 0) redraw(context),
                c.ButtonRelease => break,
                else => {},
            }
        }
        if (target.accepts) {
            const time = event.xbutton.time;
            _ = c.XSetSelectionOwner(display, protocol.atom(.XdndSelection), protocol.window, time);
            protocol.send(target.window, .XdndDrop, .{ 0, @bitCast(time), 0, 0 });
        } else if (target.window != c.None) protocol.send(target.window, .XdndLeave, @splat(0));
        _ = c.XUngrabPointer(display, c.CurrentTime);
    }

    /// Returns whether the request was for the file.
    pub fn answer(drag: Drag, request: *const c.XSelectionRequestEvent) bool {
        const protocol = drag.protocol;
        if (drag.path == null or request.selection != protocol.atom(.XdndSelection)) return false;
        const text = drag.textOf(request.target);
        defer if (text) |bytes| gpa.free(bytes);
        if (text) |bytes| if (request.property != c.None) {
            _ = c.XChangeProperty(protocol.display, request.requestor, request.property, request.target, 8, c.PropModeReplace, bytes.ptr, @intCast(bytes.len));
        };
        var event = std.mem.zeroes(c.XEvent);
        event.xselection = .{
            .type = c.SelectionNotify,
            .requestor = request.requestor,
            .selection = request.selection,
            .target = request.target,
            .time = request.time,
            .property = if (text != null) request.property else c.None,
        };
        _ = c.XSendEvent(protocol.display, request.requestor, c.False, 0, &event);
        return true;
    }

    /// The address of the file, or nothing if we do not have it in that form.
    fn textOf(drag: Drag, kind: c.Atom) ?[]const u8 {
        const is_list = kind == drag.protocol.atom(.@"text/uri-list");
        if (!is_list and kind != drag.protocol.atom(.@"text/plain")) return null;
        const path = std.Io.Dir.cwd().realPathFileAlloc(io, drag.path.?, gpa) catch return null;
        defer gpa.free(path);
        const address = uri.ofPath(gpa, path) catch common.oom();
        if (!is_list) return address;
        defer gpa.free(address);
        return std.mem.concat(gpa, u8, &.{ address, "\r\n" }) catch common.oom();
    }
};

/// Waits until the pointer is a bit away from where it was. False if the button is released.
fn movesFar(display: *c.Display) bool {
    var start: ?[2]c_int = null;
    var event: c.XEvent = undefined;
    while (true) {
        _ = c.XNextEvent(display, &event);
        switch (event.type) {
            c.ButtonRelease => return false,
            c.MotionNotify => {
                const x = event.xmotion.x_root;
                const y = event.xmotion.y_root;
                const from = start orelse {
                    start = .{ x, y };
                    continue;
                };
                const dx: i64 = x - from[0];
                const dy: i64 = y - from[1];
                if (dx * dx + dy * dy > threshold * threshold) return true;
            },
            else => {},
        }
    }
}

/// The window under the pointer, if it wants files.
const Target = struct {
    protocol: Protocol,
    window: c.Window = c.None,
    accepts: bool = false,
    wants_positions: bool = true,
    /// Where the answer to a position is the same
    area: struct { x: c_long = 0, y: c_long = 0, width: c_long = 0, height: c_long = 0 } = .{},

    fn onMotion(target: *Target, event: *const c.XMotionEvent) void {
        const protocol = target.protocol;
        const window = target.find() catch return;
        if (window != target.window) {
            if (target.window != c.None) protocol.send(target.window, .XdndLeave, @splat(0));
            target.* = .{ .protocol = protocol, .window = window };
            if (window == c.None) return;
            protocol.send(window, .XdndEnter, .{ xdnd.version << 24, @bitCast(protocol.atom(.@"text/uri-list")), 0, 0 });
        }
        if (window == c.None or !target.wants_positions and target.contains(event.x_root, event.y_root)) return;
        const position = @as(c_long, event.x_root) << 16 | event.y_root;
        protocol.send(window, .XdndPosition, .{ 0, position, @bitCast(event.time), @bitCast(protocol.atom(.XdndActionCopy)) });
    }

    /// The one that is nearest to the root window.
    fn find(target: Target) error{Lost}!c.Window {
        const display = target.protocol.display;
        var window = c.XDefaultRootWindow(display);
        while (true) {
            if (target.takesFiles(window)) return window;
            var root: c.Window = undefined;
            var child: c.Window = undefined;
            var unused: c_int = undefined;
            var buttons: c_uint = undefined;
            if (c.XQueryPointer(display, window, &root, &child, &unused, &unused, &unused, &unused, &buttons) == 0) return error.Lost;
            if (child == c.None) return c.None;
            window = child;
        }
    }

    /// It can name the only types that it wants after the version.
    fn takesFiles(target: Target, window: c.Window) bool {
        const values = target.protocol.readAtoms(window, .XdndAware) orelse return false;
        defer _ = c.XFree(values.ptr);
        if (values[0] < 3) return false;
        return values.len == 1 or std.mem.findScalar(c.Atom, values[1..], target.protocol.atom(.@"text/uri-list")) != null;
    }

    fn contains(target: Target, x: c_long, y: c_long) bool {
        const area = target.area;
        return x >= area.x and y >= area.y and x < area.x + area.width and y < area.y + area.height;
    }

    /// The answer to a position.
    fn onMessage(target: *Target, event: *const c.XClientMessageEvent) void {
        if (event.message_type != target.protocol.atom(.XdndStatus) or target.window == c.None) return;
        const values = event.data.l;
        target.accepts = values[1] & 1 != 0;
        target.wants_positions = !target.accepts or values[1] & 2 != 0;
        target.area = .{
            .x = values[2] >> 16 & 0xffff,
            .y = values[2] & 0xffff,
            .width = values[3] >> 16 & 0xffff,
            .height = values[3] & 0xffff,
        };
    }
};

// From the xdnd library, copyright (C) 1996-2000 Paul Sheer

const cursor_width = 29;
const cursor_height = 25;

const cursor_bits = [_]u8{
    0x00, 0x00, 0x00, 0x00, 0xfe, 0xff, 0x0f, 0x00, 0x02, 0x00, 0x08, 0x01,
    0x02, 0x00, 0x08, 0x01, 0x02, 0x00, 0x08, 0x01, 0x02, 0x00, 0xe8, 0x0f,
    0x02, 0x00, 0x08, 0x01, 0x02, 0x00, 0x08, 0x01, 0x02, 0x00, 0x08, 0x01,
    0x02, 0x00, 0x08, 0x00, 0x02, 0x04, 0x08, 0x00, 0x02, 0x0c, 0x08, 0x00,
    0x02, 0x1c, 0x08, 0x00, 0x02, 0x3c, 0x08, 0x00, 0x02, 0x7c, 0x08, 0x00,
    0x02, 0xfc, 0x08, 0x00, 0x02, 0xfc, 0x09, 0x00, 0x02, 0xfc, 0x0b, 0x00,
    0x02, 0x7c, 0x08, 0x00, 0xfe, 0x6d, 0x0f, 0x00, 0x00, 0xc4, 0x00, 0x00,
    0x00, 0xc0, 0x00, 0x00, 0x00, 0x80, 0x01, 0x00, 0x00, 0x80, 0x01, 0x00,
    0x00, 0x00, 0x00, 0x00,
};

const cursor_mask = [_]u8{
    0xff, 0xff, 0x1f, 0x00, 0xff, 0xff, 0xff, 0x1f, 0xff, 0xff, 0xff, 0x1f,
    0x07, 0x00, 0xfc, 0x1f, 0x07, 0x00, 0xfc, 0x1f, 0x07, 0x00, 0xfc, 0x1f,
    0x07, 0x00, 0xfc, 0x1f, 0x07, 0x00, 0xfc, 0x1f, 0x07, 0x00, 0xfc, 0x1f,
    0x07, 0x06, 0xfc, 0x1f, 0x07, 0x0e, 0xfc, 0x1f, 0x07, 0x1e, 0x1c, 0x00,
    0x07, 0x3e, 0x1c, 0x00, 0x07, 0x7e, 0x1c, 0x00, 0x07, 0xfe, 0x1c, 0x00,
    0x07, 0xfe, 0x1d, 0x00, 0x07, 0xfe, 0x1f, 0x00, 0x07, 0xfe, 0x1f, 0x00,
    0xff, 0xff, 0x1f, 0x00, 0xff, 0xff, 0x1e, 0x00, 0xff, 0xef, 0x1f, 0x00,
    0x00, 0xe6, 0x01, 0x00, 0x00, 0xc0, 0x03, 0x00, 0x00, 0xc0, 0x03, 0x00,
    0x00, 0x80, 0x01, 0x00,
};

fn createCursor(display: *c.Display) c.Cursor {
    const root = c.XDefaultRootWindow(display);
    const picture = c.XCreateBitmapFromData(display, root, &cursor_bits, cursor_width, cursor_height);
    defer _ = c.XFreePixmap(display, picture);
    const mask = c.XCreateBitmapFromData(display, root, &cursor_mask, cursor_width, cursor_height);
    defer _ = c.XFreePixmap(display, mask);
    var black = std.mem.zeroes(c.XColor);
    var white = black;
    white.red = 0xffff;
    white.green = 0xffff;
    white.blue = 0xffff;
    return c.XCreatePixmapCursor(display, picture, mask, &black, &white, 10, 10);
}
