//! The main window: a button for each section, the section that is visible, and what belongs to all.

const std = @import("std");
const common = @import("common.zig");
const alert = @import("alert.zig");
const balloon = @import("balloon.zig");
const host_zig = @import("host.zig");
const defaults = @import("defaults.zig");
const settings = @import("settings.zig");
const settingsfile = @import("settingsfile.zig");
const render = @import("render");
const resources = @import("resources.zig");
const Screen = @import("screen.zig").Screen;
const ui = @import("ui");
const textfonts = @import("textfonts.zig");
const toplevel = @import("toplevel.zig");
const Version = @import("version.zig").Version;
const c = common.c;
const tr = common.tr;
const Section = host_zig.Section;

const Entry = struct {
    section: Section,
    /// Whether it has been visible.
    exists: bool = false,
};

var entries = [_]Entry{
    .{ .section = .of(@import("focus.zig").Focus) },
    .{ .section = .of(@import("windowhandling.zig").WindowHandling) },
    .{ .section = .of(@import("menupreferences.zig").MenuPreferences) },
    .{ .section = .of(@import("icons.zig").Icons) },
    .{ .section = .of(@import("preferences.zig").Preferences) },
    .{ .section = .of(@import("paths.zig").Paths) },
    .{ .section = .of(@import("docks.zig").Docks) },
    .{ .section = .of(@import("workspace.zig").Workspace) },
    .{ .section = .of(@import("configurations.zig").Configurations) },
    .{ .section = .of(@import("menu.zig").MenuSection) },
    .{ .section = .of(@import("keyboardshortcuts.zig").KeyboardShortcuts) },
    .{ .section = .of(@import("hotcorners.zig").HotCorners) },
    .{ .section = .of(@import("mousesettings.zig").MouseSettings) },
    .{ .section = .of(@import("appearance.zig").Appearance) },
    .{ .section = .of(@import("fonts.zig").Fonts) },
    .{ .section = .of(@import("expert.zig").Expert) },
};
/// The one that is visible.
var current: ?*Entry = null;

var screen: *const Screen = undefined;
var window: toplevel.TopLevel = undefined;
/// Everything in it except for the sections.
var host: host_zig.Host = undefined;
/// Where the buttons of the sections are.
var strip: *ui.Widget = undefined;
/// What happens while the program starts.
var status: *ui.Widget = undefined;
var balloons: *ui.Widget = undefined;

/// Of the panel.
const Page = enum { start, section };

const width = 520;
const height = 390;

pub fn open(on: *const Screen) error{OutOfMemory}!void {
    screen = on;
    loadIcon();
    try createWindow();
    try host.initWindow(&window);
    try addWidgets();
    host.finish();
    window.map();
    say(tr("Loading Window Maker configuration files..."));
    try loadSettings();
    say(tr("Initializing configuration panels..."));
    try addButtons();
    say("");
}

fn loadIcon() void {
    const path = resources.find("WPrefs.png") orelse return;
    defer common.gpa.free(path);
    const image = c.RLoadImage(screen.context, path, 0) orelse
        return common.warning(@src(), tr("could not load image file %s:%s"), .{ path.ptr, c.RMessageForError(c.RErrorCode) });
    defer c.RReleaseImage(image);
    toplevel.setIcon(screen.display, screen.context, image);
}

fn createWindow() error{OutOfMemory}!void {
    try window.create(screen, .{
        .name = "wprefs",
        .title = tr("Window Maker Preferences"),
        .icon_title = tr("Preferences"),
        .style = .{ .closable = true, .miniaturizable = true },
        .w = width,
        .h = height,
        .on_close = .init(&host, quit),
    });
    host_zig.main_window = &window;
    window.setMinSize(width, height);
    window.setMaxSize(width, height);
    window.setProcess();
    if (toplevel.copyIcon()) |image| {
        defer image.release();
        try window.setPicture(image);
    }
}

fn addWidgets() error{OutOfMemory}!void {
    const panel = &host.panel;
    strip = try panel.addArea(.{ .x = 10, .y = 10, .w = 500, .h = 87 }, .{ .length = 0, .scroller = .{ .horizontal = true, .has_arrows = false } });
    _ = try panel.addButton(.{ .x = 425, .y = 350, .w = 80, .h = 28 }, .{ .text = tr("Close"), .font = host.font }, .init(&host, onClose));
    balloons = try panel.addButton(.{ .x = 15, .y = 350, .w = 200, .h = 28 }, .{ .kind = .@"switch", .text = tr("Balloon Help"), .font = host.font }, .init(&host, onBalloons));
    const wanted = defaults.boolean("BalloonHelp");
    balloons.setSelected(wanted);
    balloon.setEnabled(wanted);

    panel.adding_to = ui.onPage(@backingInt(Page.start));
    const font = textfonts.open("Lucida Sans,URW Gothic L,Times New Roman,serif:bold:pixelsize=26:antialias=true") orelse host.boldFontOfSize(24);
    _ = try addLabel(155, 60, tr("Window Maker Preferences"), font);
    const version = try common.print(tr("Version %s"), .{c.VERSION});
    defer common.gpa.free(version);
    _ = try addLabel(225, 20, version, host.font);
    status = try addLabel(255, 60, tr("Starting..."), host.font);

    panel.adding_to = ui.onPage(@backingInt(Page.section));
    _ = try panel.addFrame(.{ .x = -2, .y = 105, .w = host_zig.frame_width, .h = 235 }, "", host.font);
    _ = try panel.addButton(.{ .x = 335, .y = 350, .w = 80, .h = 28 }, .{ .text = tr("Save"), .font = host.font }, .init(&host, onSave));
    panel.adding_to = null;
}

fn addLabel(y: i32, h: i32, text: []const u8, font: *render.Font) error{OutOfMemory}!*ui.Widget {
    return host.panel.addLabel(.{ .x = 8, .y = y, .w = width - 16, .h = h }, .{ .text = text, .font = font, .alignment = .center, .wrap = true });
}

/// The text has to stay valid.
fn say(text: []const u8) void {
    status.setLabel(text);
    host.update();
    _ = c.XFlush(host.display);
}

// The sections

fn addButtons() error{OutOfMemory}!void {
    const size = 64;
    strip.kind.area.length = entries.len * size;
    strip.paint();
    const visible = strip.kind.area.viewport(strip.place);
    host.panel.adding_in = strip;
    defer host.panel.adding_in = null;
    for (&entries, 0..) |*entry, i| {
        const place: render.Rect = .{ .x = visible.x + @as(i32, @intCast(i)) * size, .y = visible.y, .w = size, .h = size };
        const button = try host.panel.addButton(place, .{
            .kind = .radio,
            .text = "",
            .font = host.font,
            .images = .{ .normal = host.loadShades(entry.section.icon), .edge = .white },
        }, .init(entry, showSection));
        button.hint = tr(entry.section.description);
    }
}

fn showSection(entry: *Entry, _: *ui.Widget) void {
    if (current == entry) return;
    host.panel.showPage(@backingInt(Page.section));
    // The section may ask something
    host.update();
    const section = &entry.section;
    if (!entry.exists) createSection(section);
    entry.exists = true;
    window.setTitle(tr(section.title));
    section.show();
    if (current) |old| old.section.hide();
    current = entry;
}

fn createSection(section: *const Section) void {
    settings.own.refresh();
    section.create();
    settingsfile.is_noting = true;
    defer settingsfile.is_noting = false;
    section.store();
}

// The buttons

fn onClose(_: *host_zig.Host, _: *ui.Widget) void {
    quit(&host);
}

fn quit(_: *host_zig.Host) void {
    for (&entries) |*entry| if (entry.exists) entry.section.close();
    c.exit(0);
}

fn onBalloons(_: *host_zig.Host, _: *ui.Widget) void {
    const wanted = balloons.isSelected();
    balloon.setEnabled(wanted);
    defaults.setBoolean("BalloonHelp", wanted);
}

fn onSave(_: *host_zig.Host, _: *ui.Widget) void {
    host.update();
    for (&entries) |*entry| if (entry.exists) {
        entry.section.store();
        entry.section.save();
    };
    settings.own.save() catch {
        const message = std.mem.concatWithSentinel(common.gpa, u8, &.{ tr("Could not save the settings in this file:\n"), settings.own.path }, 0) catch common.oom();
        defer common.gpa.free(message);
        return tell(tr("Error"), message);
    };
    reconfigure();
}

/// The window manager reads its settings again.
fn reconfigure() void {
    const display = host.display;
    const root = c.XDefaultRootWindow(display);
    var event = std.mem.zeroes(c.XEvent);
    event.xclient.type = c.ClientMessage;
    event.xclient.message_type = c.XInternAtom(display, "_WINDOWMAKER_COMMAND", c.False);
    event.xclient.window = root;
    event.xclient.format = 8;
    const command = "Reconfigure";
    for (event.xclient.data.b[0..command.len], command) |*to, from| to.* = @intCast(from);
    _ = c.XSendEvent(display, root, c.False, c.SubstructureRedirectMask, &event);
    _ = c.XFlush(display);
}

fn tell(title: [:0]const u8, message: [:0]const u8) void {
    alert.tell(screen, &window, title, message);
}

/// The format is that of printf().
fn complain(format: [*:0]const u8, args: anytype) error{OutOfMemory}!void {
    const message = try common.print(format, args);
    defer common.gpa.free(message);
    tell(tr("Error"), message);
}

fn loadSettings() error{OutOfMemory}!void {
    settings.loadOwn() catch |err| try complain(switch (err) {
        error.Damaged => tr("Window Maker domain (%s) is corrupted!"),
        error.Unreadable => tr("Could not load Window Maker domain (%s) from defaults database."),
    }, .{settings.own.path.ptr});
    try checkVersion();
    settings.loadSystem() catch |err| try complain(switch (err) {
        error.Damaged => tr("Window Maker domain (%s) is corrupted!"),
        error.Unreadable => tr("Could not load global Window Maker domain (%s)."),
    }, .{settings.system_path.ptr});
}

fn checkVersion() error{OutOfMemory}!void {
    const version = Version.ofWindowManager() catch |err| {
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.NoAnswer => {
                common.failure(@src(), tr("could not extract version information from Window Maker"), .{});
                common.fatal(@src(), tr("Make sure wmaker is in your search path."), .{});
                tell(tr("Error"), tr("Could not extract version from Window Maker. Make sure it is correctly installed and is in your PATH environment variable."));
            },
            error.Unknown => tell(tr("Error"), tr("Could not extract version from Window Maker. Make sure it is correctly installed and the path where it installed is in the PATH environment variable.")),
        }
        c.exit(1);
    };
    const n = version.numbers;
    if (version.isTooOld()) {
        try complain(tr("WPrefs only supports Window Maker 0.18.0 or newer.\nThe version installed is %i.%i.%i\n"), .{ n[0], n[1], n[2] });
        c.exit(1);
    }
    if (version.isTooNew()) {
        const message = try common.print(tr("Window Maker %i.%i.%i, which is installed in your system, is not fully supported by this version of WPrefs."), .{ n[0], n[1], n[2] });
        defer common.gpa.free(message);
        tell(tr("Warning"), message);
    }
}
