//! Copies a file or the input into a cut buffer.

const std = @import("std");
const common = @import("common.zig");
const options = @import("options.zig");
const c = common.c;
const gpa = common.gpa;
const Arguments = options.Arguments;

const limit = 64 * 1024;

const help =
    \\Copies data from FILE or stdin into X cut buffer.
    \\
    \\  -display <display>              display to use
    \\  --cutbuffer <number>            cutbuffer number to put data
    \\  --no-limit                      do not limit size of input data
    \\  --clear-selection               clears the current PRIMARY selection
    \\  -h, --help                      display this help and exit
    \\  -v, --version                   output version information and exit
;

const Option = enum { help, version, cutbuffer, display, clear_selection, no_limit };

const names = std.StaticStringMap(Option).initComptime(.{
    .{ "-h", .help },
    .{ "--help", .help },
    .{ "-v", .version },
    .{ "--version", .version },
    .{ "-cutbuffer", .cutbuffer },
    .{ "--cutbuffer", .cutbuffer },
    .{ "-display", .display },
    .{ "-clearselection", .clear_selection },
    .{ "--clear-selection", .clear_selection },
    .{ "-nolimit", .no_limit },
    .{ "--no-limit", .no_limit },
});

pub export fn main(count: c_int, values: [*]const [*:0]const u8) c_int {
    var arguments: Arguments = .of(count, values);
    var file: ?[:0]const u8 = null;
    var buffer: ?u3 = null;
    var display_name: [:0]const u8 = "";
    var is_limited = true;
    var clears_selection = false;
    while (arguments.next()) |argument| {
        if (!std.mem.startsWith(u8, argument, "-")) {
            file = argument;
            continue;
        }
        switch (names.get(argument) orelse arguments.refuse()) {
            .help => arguments.printHelp("[OPTIONS] [FILE]", help),
            .version => arguments.printVersion(),
            .cutbuffer => buffer = arguments.cutBuffer(),
            .display => display_name = arguments.value(),
            .clear_selection => clears_selection = true,
            .no_limit => is_limited = false,
        }
    }

    const input = if (file) |name| c.open(name, c.O_RDONLY) else c.STDIN_FILENO;
    if (input == -1) arguments.failWithReason("could not open \"{s}\"", .{file.?});
    if (!options.isOpen(input)) arguments.failWithReason("could not read \"stdin\"", .{});

    // Before we wait for the input
    const display = arguments.openDisplay(display_name);
    defer _ = c.XCloseDisplay(display);
    _ = c.XSetErrorHandler(rememberError);

    const data = readAll(input, if (is_limited) limit else std.math.maxInt(usize)) catch |e| switch (e) {
        error.OutOfMemory => common.oom(),
        error.TooLong => arguments.fail("too much data in input - more than {d} bytes\n" ++
            "  use the -nolimit argument to remove the limit check.", .{limit}),
        error.Failed => arguments.failWithReason("could not read \"{s}\"", .{file orelse "stdin"}),
    };
    if (clears_selection) _ = c.XSetSelectionOwner(display, c.XA_PRIMARY, c.None, c.CurrentTime);
    if (data.len == 0) return 1;

    if (buffer == null) rotate(display);
    store(display, buffer orelse 0, data);
    if (last_error != c.Success) {
        var text: [256]u8 = undefined;
        _ = c.XGetErrorText(display, last_error, &text, text.len);
        arguments.fail("could not store the data, {s}", .{std.mem.sliceTo(&text, 0)});
    }
    return 0;
}

fn readAll(input: c_int, longest: usize) error{ OutOfMemory, TooLong, Failed }![]const u8 {
    var data: std.ArrayList(u8) = .empty;
    while (true) {
        try data.ensureUnusedCapacity(gpa, 4096);
        const free = data.unusedCapacitySlice();
        const length = c.read(input, free.ptr, free.len);
        if (length < 0) return error.Failed;
        if (length == 0) return data.items;
        data.items.len += @intCast(length);
        if (data.items.len > longest) return error.TooLong;
    }
}

var last_error: c_int = c.Success;

fn rememberError(_: ?*c.Display, event: [*c]c.XErrorEvent) callconv(.c) c_int {
    last_error = event.*.error_code;
    return 0;
}

const buffers = [_]c.Atom{
    c.XA_CUT_BUFFER0, c.XA_CUT_BUFFER1, c.XA_CUT_BUFFER2, c.XA_CUT_BUFFER3,
    c.XA_CUT_BUFFER4, c.XA_CUT_BUFFER5, c.XA_CUT_BUFFER6, c.XA_CUT_BUFFER7,
};

/// Each buffer gets what the one before it had. That only works if there are all of them.
fn rotate(display: *c.Display) void {
    var count: c_int = 0;
    const list: ?[*]c.Atom = c.XListProperties(display, c.XDefaultRootWindow(display), &count);
    defer if (list) |atoms| {
        _ = c.XFree(atoms);
    };
    const known: []const c.Atom = if (list) |atoms| atoms[0..@intCast(count)] else &.{};
    for (buffers, 0..) |buffer, i| {
        if (std.mem.findScalar(c.Atom, known, buffer) == null) _ = c.XStoreBuffer(display, "", 0, @intCast(i));
    }
    _ = c.XRotateBuffers(display, 1);
}

/// In parts, because the length of a request is limited. Sets last_error.
fn store(display: *c.Display, number: u3, data: []const u8) void {
    _ = c.XSync(display, c.False);
    last_error = c.Success;
    // Nobody should see only the first parts
    _ = c.XGrabServer(display);
    var parts = std.mem.window(u8, data, 128 * 1024, 128 * 1024);
    var mode: c_int = c.PropModeReplace;
    while (parts.next()) |part| {
        _ = c.XChangeProperty(display, c.XDefaultRootWindow(display), buffers[number], c.XA_STRING, 8, mode, part.ptr, @intCast(part.len));
        mode = c.PropModeAppend;
    }
    _ = c.XUngrabServer(display);
    _ = c.XSync(display, c.False);
}
