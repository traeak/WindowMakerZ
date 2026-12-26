//! Magnifies the part of the screen that is around the pointer.

const std = @import("std");
const common = @import("common.zig");
const Arguments = @import("options.zig").Arguments;
const windows = @import("wmagnify/window.zig");
const c = common.c;

const help =
    "Options:\n" ++
    "  -display <display>\tdisplay where the magnification is shown\n" ++
    "  -m <number>\t\tchange magnification factor (default 2)\n" ++
    "  -r <number>\t\tchange refresh delay, in milliseconds (default 200)\n" ++
    "  -vdisplay <display>\tdisplay from which the magnification is taken\n" ++
    "  -h, --help\t\tdisplay this help page\n" ++
    "Keys:\n" ++
    "  1,2,3,4,5,6,7,8,9\tchange the magnification factor\n" ++
    "  <space>, f\t\tfreeze the 'camera', making it magnify only the current\n" ++
    "\t\t\tposition\n" ++
    "  n\t\t\tcreate a new window\n" ++
    "  m\t\t\tshow/hide the pointer hotspot mark";

const Option = enum { help, display, viewed, factor, delay };

const names = std.StaticStringMap(Option).initComptime(.{
    .{ "-h", .help },
    .{ "--help", .help },
    .{ "-display", .display },
    .{ "-vdisplay", .viewed },
    .{ "-m", .factor },
    .{ "-r", .delay },
});

pub export fn main(count: c_int, values: [*][*:0]u8) c_int {
    var left = count;
    c.WMInitializeApplication("Magnify", &left, @ptrCast(values));

    var arguments: Arguments = .of(left, @ptrCast(values));
    var display_name: [:0]const u8 = "";
    var viewed_name: ?[:0]const u8 = null;
    var factor: c_int = 2;
    var delay: c_int = 200;
    while (arguments.next()) |argument| switch (names.get(argument) orelse arguments.refuse()) {
        .help => arguments.printHelp("[options]", help),
        .display => display_name = arguments.value(),
        .viewed => viewed_name = arguments.value(),
        .factor => {
            const text = arguments.value();
            factor = c.atoi(text);
            if (factor < 1 or factor > 32) arguments.fail("invalid magnification factor ``{s}''", .{text});
        },
        .delay => {
            const text = arguments.value();
            delay = c.atoi(text);
            if (delay < 1) arguments.fail("invalid refresh rate ``{s}''", .{text});
        },
    };

    const display = arguments.openDisplay(display_name);
    const viewed = if (viewed_name) |name| c.XOpenDisplay(name) orelse
        arguments.fail("could not open display \"{s}\" to be viewed", .{std.mem.span(c.XDisplayName(name))}) else display;

    // The pixels come from the root window, so the windows need its visual
    var attributes = std.mem.zeroes(c.RContextAttributes);
    attributes.flags = c.RC_RenderMode | c.RC_DefaultVisual;
    attributes.render_mode = c.RDitheredRendering;
    const number = c.XDefaultScreen(display);
    const context = c.RCreateContext(display, number, &attributes) orelse
        arguments.fail("{s}", .{std.mem.span(c.RMessageForError(c.RErrorCode))});
    const screen = c.WMCreateScreenWithRContext(display, number, context) orelse return 1;

    var program: windows.Program = .{
        .display = display,
        .viewed = viewed,
        .screen = screen,
        .delay = delay,
        .gc = c.XCreateGC(display, c.XDefaultRootWindow(display), 0, null),
        .horizontal_mark = c.WMCreateNamedColor(screen, "#ff0000", c.False).?,
        .vertical_mark = c.WMCreateNamedColor(screen, "#00ff00", c.False).?,
    };
    windows.Window.open(&program, factor);
    c.WMScreenMainLoop(screen);
    return 0;
}
