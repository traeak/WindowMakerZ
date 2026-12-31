//! Prints a cut buffer or a selection.

const std = @import("std");
const common = @import("common.zig");
const options = @import("options.zig");
const c = common.c;
const Arguments = options.Arguments;

const help =
    \\Copies data from X selection or cutbuffer to stdout.
    \\
    \\  -display display         display to use
    \\  --cutbuffer number       cutbuffer number to get data from
    \\  --selection [selection]  reads data from named selection instead of cutbuffer
    \\  -h, --help               display this help and exit
    \\  -v, --version            output version information and exit
;

const Option = enum { help, version, selection, display, cutbuffer };

const names = std.StaticStringMap(Option).initComptime(.{
    .{ "-h", .help },
    .{ "--help", .help },
    .{ "-v", .version },
    .{ "--version", .version },
    .{ "-selection", .selection },
    .{ "--selection", .selection },
    .{ "-display", .display },
    .{ "-cutbuffer", .cutbuffer },
    .{ "--cutbuffer", .cutbuffer },
});

pub export fn main(count: c_int, values: [*]const [*:0]const u8) c_int {
    var arguments: Arguments = .of(count, values);
    var buffer: u3 = 0;
    var display_name: [:0]const u8 = "";
    var selection: ?[:0]const u8 = null;
    while (arguments.next()) |argument| switch (names.get(argument) orelse arguments.refuse()) {
        .help => arguments.printHelp("[OPTIONS]", help),
        .version => arguments.printVersion(),
        .selection => selection = arguments.next() orelse "PRIMARY",
        .display => display_name = arguments.value(),
        .cutbuffer => buffer = arguments.cutBuffer(),
    };

    if (!options.isOpen(c.STDOUT_FILENO)) arguments.failWithReason("could not write", .{});
    const display = arguments.openDisplay(display_name);
    defer _ = c.XCloseDisplay(display);

    const selected = if (selection) |name| read(display, name) else null;
    writeAll(selected orelse stored(display, buffer) orelse return 1) catch return std.c._errno().*;
    return 0;
}

fn stored(display: *c.Display, buffer: u3) ?[]const u8 {
    var length: c_int = 0;
    const data: [*]const u8 = c.XFetchBuffer(display, &length, buffer) orelse return null;
    return data[0..@intCast(length)];
}

/// Nothing if the owner does not answer, or not with a text.
fn read(display: *c.Display, name: [:0]const u8) ?[]const u8 {
    const selection = c.XInternAtom(display, name, c.False);
    const property = c.XInternAtom(display, "CLIPBOARD", c.False);
    const window = c.XCreateSimpleWindow(display, c.XDefaultRootWindow(display), 0, 0, 1, 1, 0, 0, 0);
    const time = now(display, window);
    // Old programs only know the second one, which has no characters outside of Latin-1
    const kinds = [_]c.Atom{ c.XInternAtom(display, "UTF8_STRING", c.False), c.XA_STRING };
    for (kinds) |kind| {
        _ = c.XConvertSelection(display, selection, kind, property, window, time);
        switch (waitForAnswer(display, window, kind)) {
            .sent => return receive(display, window, property, kind),
            .refused, .silent => {},
        }
    }
    return null;
}

fn receive(display: *c.Display, window: c.Window, property: c.Atom, wanted: c.Atom) ?[]const u8 {
    var kind: c.Atom = c.None;
    var bits: c_int = 0;
    var length: c_ulong = 0;
    var rest: c_ulong = 0;
    var data: ?[*]u8 = null;
    const longest = 4 * 1024 * 1024;
    if (c.XGetWindowProperty(display, window, property, 0, longest / 4, c.False, wanted, &kind, &bits, &length, &rest, &data) != c.Success) return null;
    if (kind != wanted or bits != 8) return null;
    return (data orelse return null)[0..length];
}

/// The standard for selections does not allow CurrentTime. The time comes with the event for a
/// change of a property.
fn now(display: *c.Display, window: c.Window) c.Time {
    _ = c.XSelectInput(display, window, c.PropertyChangeMask);
    _ = c.XStoreName(display, window, "wxpaste");
    var event: c.XEvent = undefined;
    while (true) {
        _ = c.XNextEvent(display, &event);
        if (event.type == c.PropertyNotify) return event.xproperty.time;
    }
}

const Answer = enum { sent, refused, silent };

/// Waits for a second.
fn waitForAnswer(display: *c.Display, window: c.Window, kind: c.Atom) Answer {
    const end = milliseconds() + 1000;
    while (true) {
        while (c.XPending(display) > 0) {
            var event: c.XEvent = undefined;
            _ = c.XNextEvent(display, &event);
            if (event.type == c.SelectionNotify and event.xselection.requestor == window and event.xselection.target == kind)
                return if (event.xselection.property != c.None) .sent else .refused;
        }
        const left = end - milliseconds();
        if (left <= 0) return .silent;
        var connection: c.struct_pollfd = .{ .fd = c.XConnectionNumber(display), .events = c.POLLIN, .revents = 0 };
        _ = c.poll(&connection, 1, @intCast(left));
    }
}

fn milliseconds() i64 {
    var time: c.struct_timespec = undefined;
    _ = c.clock_gettime(c.CLOCK_MONOTONIC, &time);
    return time.tv_sec * 1000 + @divTrunc(time.tv_nsec, 1_000_000);
}

/// The reason is in errno.
fn writeAll(data: []const u8) error{Failed}!void {
    var left = data;
    while (left.len > 0) {
        const written = c.write(c.STDOUT_FILENO, left.ptr, left.len);
        if (written >= 0) {
            left = left[@intCast(written)..];
        } else switch (std.c._errno().*) {
            c.EINTR => {},
            // Somebody else made it nonblocking
            c.EAGAIN => {
                var output: c.struct_pollfd = .{ .fd = c.STDOUT_FILENO, .events = c.POLLOUT, .revents = 0 };
                _ = c.poll(&output, 1, -1);
            },
            else => return error.Failed,
        }
    }
}
