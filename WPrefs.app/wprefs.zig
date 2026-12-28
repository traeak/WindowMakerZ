//! WPrefs, the preferences program of Window Maker.

const std = @import("std");
const common = @import("common.zig");
const defaults = @import("defaults.zig");
const events = @import("events.zig");
const host = @import("host.zig");
const base = @import("base");
const proplist = base.proplist;
const Screen = @import("screen.zig").Screen;
const textfonts = @import("textfonts.zig");
const toplevel = @import("toplevel.zig");
const window = @import("window.zig");
const c = common.c;
const tr = common.tr;

pub export fn main(count: c_int, arguments: [*c][*c]u8) c_int {
    var argc = count;
    c.WMInitializeApplication("WPrefs", &argc, arguments);
    base.message.program = arguments[0];
    findResources();
    if (@hasDecl(c, "I18N")) openTranslations();

    const argv: []const [*:0]const u8 = @ptrCast(arguments[0..@intCast(argc)]);
    const display_name = readOptions(argv) catch |err| return if (err == error.Finished) 0 else 1;
    const display = c.XOpenDisplay(display_name) orelse {
        common.fatal(@src(), tr("could not open display %s"), .{c.XDisplayName(display_name)});
        return 1;
    };
    const screen = start(display) catch {
        common.fatal(@src(), tr("could not initialize application"), .{});
        return 1;
    };
    proplist.case_sensitive = false;
    toplevel.createLeader(display, argv);
    window.open(&screen) catch common.oom();

    while (true) {
        var event = events.next(display);
        host.handleEvent(&event);
    }
}

fn start(display: *c.Display) error{ Unsupported, FontNotFound }!Screen {
    const screen: Screen = try .open(display);
    defaults.read();
    try textfonts.init(display);
    return screen;
}

/// The images, which may also be beside the program or in the directory above it.
fn findResources() void {
    for ([_][*:0]const u8{ c.RESOURCE_PATH, ".", ".." }) |path| {
        c.WMSetResourcePath(path);
        c.wfree(c.WMPathForResourceOfType("WPrefs.png", null) orelse continue);
        return;
    }
}

extern "c" fn bindtextdomain(domain: [*:0]const u8, directory: [*:0]const u8) ?[*:0]const u8;
extern "c" fn bind_textdomain_codeset(domain: [*:0]const u8, codeset: [*:0]const u8) ?[*:0]const u8;
extern "c" fn textdomain(domain: [*:0]const u8) ?[*:0]const u8;

fn openTranslations() void {
    _ = bindtextdomain("WPrefs", std.c.getenv("NLSPATH") orelse c.LOCALEDIR);
    _ = bind_textdomain_codeset("WPrefs", "UTF-8");
    _ = textdomain("WPrefs");
    if (c.XSupportsLocale() == 0) common.warning(@src(), tr("X server does not support locale"), .{});
    if (c.XSetLocaleModifiers("") == null) common.warning(@src(), tr("cannot set locale modifiers"), .{});
}

/// Returns the name of the display.
fn readOptions(argv: []const [*:0]const u8) error{ Finished, Invalid }![*:0]const u8 {
    var display_name: [*:0]const u8 = "";
    var i: usize = 1;
    while (i < argv.len) : (i += 1) {
        const option = std.mem.span(argv[i]);
        if (std.mem.eql(u8, option, "-version") or std.mem.eql(u8, option, "--version")) {
            _ = c.printf("WPrefs (Window Maker) %s\n", c.VERSION);
            return error.Finished;
        }
        if (!std.mem.eql(u8, option, "-display")) {
            printHelp(argv[0]);
            return error.Finished;
        }
        i += 1;
        if (i == argv.len) {
            common.warning(@src(), tr("too few arguments for %s"), .{option.ptr});
            return error.Invalid;
        }
        display_name = argv[i];
    }
    return display_name;
}

fn printHelp(program: [*:0]const u8) void {
    _ = c.printf(tr("usage: %s [options]\n"), program);
    _ = c.puts(tr("options:"));
    _ = c.puts(tr(" -display <display>\tdisplay to be used"));
    _ = c.puts(tr(" --version\t\tprint version number and exit"));
    _ = c.puts(tr(" --help\t\tprint this message and exit"));
}
