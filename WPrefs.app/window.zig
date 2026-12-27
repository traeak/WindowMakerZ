//! The main window: a button for each section, the section that is visible, and what belongs to all.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const Version = @import("version.zig").Version;
const c = common.c;
const tr = common.tr;
const Section = host_zig.Section;

const sections = [_]Section{
    .of(@import("focus.zig").Focus),
    .of(@import("windowhandling.zig").WindowHandling),
    .of(@import("menupreferences.zig").MenuPreferences),
    .of(@import("icons.zig").Icons),
    .of(@import("preferences.zig").Preferences),
    .of(@import("paths.zig").Paths),
    .of(@import("docks.zig").Docks),
    .of(@import("workspace.zig").Workspace),
    .of(@import("configurations.zig").Configurations),
    .of(@import("menu.zig").MenuSection),
    .of(@import("keyboardshortcuts.zig").KeyboardShortcuts),
    .of(@import("hotcorners.zig").HotCorners),
    .of(@import("mousesettings.zig").MouseSettings),
    .of(@import("appearance.zig").Appearance),
    .of(@import("fonts.zig").Fonts),
    .of(@import("expert.zig").Expert),
};
/// Which have been visible.
var created: [sections.len]bool = @splat(false);
var current: ?usize = null;

var screen: *c.WMScreen = undefined;
var window: *c.WMWindow = undefined;
var strip: *c.WMScrollView = undefined;
/// With the buttons of the sections.
var buttons: *c.WMFrame = undefined;
/// Where the sections are.
var frame: *c.WMFrame = undefined;
var name: *c.WMLabel = undefined;
var version_label: *c.WMLabel = undefined;
/// What happens while the program starts.
var status: *c.WMLabel = undefined;
var save_button: *c.WMButton = undefined;
var balloons: *c.WMButton = undefined;

const width = 520;
const height = 390;

pub fn open(on: *c.WMScreen) error{OutOfMemory}!void {
    screen = on;
    const display = c.WMScreenDisplay(screen).?;
    loadIcon();
    createWindow();
    try createWidgets();
    c.WMRealizeWidget(window);

    const pid: c_long = c.getpid();
    const property = c.XInternAtom(display, "_NET_WM_PID", c.False);
    _ = c.XChangeProperty(display, c.WMWidgetXID(window), property, c.XA_CARDINAL, 32, c.PropModeReplace, @ptrCast(&pid), 1);
    c.WMSetWindowMiniwindowImage(window, c.WMGetApplicationIconImage(screen));

    c.WMMapWidget(window);
    _ = c.XFlush(display);
    c.WMSetLabelText(status, tr("Loading Window Maker configuration files..."));
    _ = c.XFlush(display);
    try loadSettings();
    c.WMSetLabelText(status, tr("Initializing configuration panels..."));
    for (0..sections.len) |i| addButton(i);
    c.WMRealizeWidget(strip);
    c.WMSetLabelText(status, "");
}

fn loadIcon() void {
    const path = c.WMPathForResourceOfType("WPrefs.png", null) orelse return;
    defer c.wfree(path);
    const image = c.RLoadImage(c.WMScreenRContext(screen), path, 0) orelse
        return common.warning(@src(), tr("could not load image file %s:%s"), .{ path, c.RMessageForError(c.RErrorCode) });
    defer c.RReleaseImage(image);
    c.WMSetApplicationIconImage(screen, image);
}

fn createWindow() void {
    window = c.WMCreateWindow(screen, "wprefs") orelse common.oom();
    host_zig.main_window = window;
    c.WMResizeWidget(window, width, height);
    c.WMSetWindowTitle(window, tr("Window Maker Preferences"));
    c.WMSetWindowCloseAction(window, onClose, null);
    c.WMSetWindowMaxSize(window, width, height);
    c.WMSetWindowMinSize(window, width, height);
    c.WMSetWindowMiniwindowTitle(window, tr("Preferences"));
}

fn createWidgets() error{OutOfMemory}!void {
    strip = c.WMCreateScrollView(window) orelse common.oom();
    c.WMResizeWidget(strip, 500, 87);
    c.WMMoveWidget(strip, 10, 10);
    c.WMSetScrollViewRelief(strip, c.WRSunken);
    c.WMSetScrollViewHasHorizontalScroller(strip, c.True);
    c.WMSetScrollViewHasVerticalScroller(strip, c.False);
    c.WMSetScrollerArrowsPosition(c.WMGetScrollViewHorizontalScroller(strip), c.WSANone);
    buttons = c.WMCreateFrame(window) orelse common.oom();
    c.WMSetFrameRelief(buttons, c.WRFlat);
    c.WMSetScrollViewContentView(strip, c.WMWidgetView(buttons));

    save_button = c.WMCreateCommandButton(window) orelse common.oom();
    c.WMResizeWidget(save_button, 80, 28);
    c.WMMoveWidget(save_button, 335, 350);
    c.WMSetButtonText(save_button, tr("Save"));
    c.WMSetButtonAction(save_button, onSave, null);
    const close = c.WMCreateCommandButton(window) orelse common.oom();
    c.WMResizeWidget(close, 80, 28);
    c.WMMoveWidget(close, 425, 350);
    c.WMSetButtonText(close, tr("Close"));
    c.WMSetButtonAction(close, onClose, null);

    balloons = c.WMCreateSwitchButton(window) orelse common.oom();
    c.WMResizeWidget(balloons, 200, 28);
    c.WMMoveWidget(balloons, 15, 350);
    c.WMSetButtonText(balloons, tr("Balloon Help"));
    c.WMSetButtonAction(balloons, onBalloons, null);
    const wanted = c.WMGetUDBoolForKey(c.WMGetStandardUserDefaults(), "BalloonHelp");
    c.WMSetButtonSelected(balloons, wanted);
    c.WMSetBalloonEnabled(screen, wanted);

    frame = c.WMCreateFrame(window) orelse common.oom();
    c.WMResizeWidget(frame, host_zig.frame_width, 235);
    c.WMMoveWidget(frame, -2, 105);
    c.WMSetFrameRelief(frame, c.WRFlat);
    name = addLabel(50, 60, tr("Window Maker Preferences"));
    const font = c.WMCreateFont(screen, "Lucida Sans,URW Gothic L,Times New Roman,serif:bold:pixelsize=26:antialias=true");
    c.WMSetLabelFont(name, font);
    c.WMReleaseFont(font);
    const version = try common.print(tr("Version %s"), .{c.VERSION});
    defer common.gpa.free(version);
    version_label = addLabel(120, 20, version);
    status = addLabel(150, 60, tr("Starting..."));

    c.WMMapSubwidgets(window);
    c.WMUnmapWidget(save_button);
}

/// In the middle of the space for the sections.
fn addLabel(y: c_int, h: c_uint, text: [:0]const u8) *c.WMLabel {
    const label = c.WMCreateLabel(frame) orelse common.oom();
    c.WMResizeWidget(label, host_zig.frame_width - 20, h);
    c.WMMoveWidget(label, 10, y);
    c.WMSetLabelTextAlignment(label, c.WACenter);
    c.WMSetLabelText(label, text);
    return label;
}

// The sections

fn addButton(i: usize) void {
    const Data = struct {
        var all: [sections.len]*c.WMButton = undefined;
    };
    const button = c.WMCreateCustomButton(buttons, c.WBBStateLightMask | c.WBBStateChangeMask) orelse common.oom();
    c.WMResizeWidget(button, 64, 64);
    c.WMMoveWidget(button, @intCast(i * 64), 0);
    c.WMSetButtonImagePosition(button, c.WIPImageOnly);
    c.WMSetButtonAction(button, onSection, @constCast(&sections[i]));
    c.WMSetBalloonTextForView(tr(sections[i].description), c.WMWidgetView(button));
    setImages(button, sections[i].icon);
    c.WMMapWidget(button);
    Data.all[i] = button;
    if (i > 0) c.WMGroupButtons(Data.all[0], button);
    c.WMResizeWidget(buttons, @intCast((i + 1) * 64), 64);
}

/// The second one is for a button that is white.
fn setImages(button: *c.WMButton, icon: [:0]const u8) void {
    const path = host_zig.locateImage(icon) orelse return;
    defer c.wfree(path);
    const setters = .{ c.WMSetButtonImage, c.WMSetButtonAltImage };
    inline for (setters, [_]c.RColor{ .{ .red = 0xae, .green = 0xaa, .blue = 0xae, .alpha = 0 }, .{ .red = 0xff, .green = 0xff, .blue = 0xff, .alpha = 0 } }) |set, color| {
        const image = c.WMCreateBlendedPixmapFromFile(screen, path, &color);
        if (image == null) common.warning(@src(), tr("could not load icon file %s"), .{path});
        set(button, image);
        if (image != null) c.WMReleasePixmap(image);
    }
}

fn onSection(_: ?*c.WMWidget, data: ?*anyopaque) callconv(.c) void {
    const chosen: *const Section = @ptrCast(@alignCast(data));
    showSection(chosen - &sections[0]);
}

fn showSection(i: usize) void {
    if (current == i) return;
    if (current == null) {
        for ([_]*c.WMLabel{ name, version_label, status }) |label| c.WMDestroyWidget(label);
        c.WMSetFrameRelief(frame, c.WRGroove);
        c.WMMapWidget(save_button);
    }
    if (!created[i]) sections[i].create(frame);
    created[i] = true;
    c.WMSetWindowTitle(window, tr(sections[i].title));
    sections[i].show();
    if (current) |old| sections[old].hide();
    current = i;
}

// The buttons

fn onClose(_: ?*c.WMWidget, _: ?*anyopaque) callconv(.c) void {
    for (sections, created) |section, exists| if (exists) section.close();
    c.WMReleaseApplication();
    c.exit(0);
}

fn onBalloons(_: ?*c.WMWidget, _: ?*anyopaque) callconv(.c) void {
    const wanted = c.WMGetButtonSelected(balloons);
    c.WMSetBalloonEnabled(screen, wanted);
    c.WMSetUDBoolForKey(c.WMGetStandardUserDefaults(), wanted, "BalloonHelp");
}

fn onSave(_: ?*c.WMWidget, _: ?*anyopaque) callconv(.c) void {
    for (sections, created) |section, exists| if (exists) section.store();
    settings.save() catch {
        const message = std.mem.concatWithSentinel(common.gpa, u8, &.{ tr("Could not save the settings in this file:\n"), std.mem.span(settings.own_path) }, 0) catch common.oom();
        defer common.gpa.free(message);
        return tell(tr("Error"), message);
    };
    reconfigure();
}

/// The window manager reads its settings again.
fn reconfigure() void {
    const display = c.WMScreenDisplay(screen).?;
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
    _ = c.WMRunAlertPanel(screen, window, title, message, tr("OK"), null, null);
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
    }, .{settings.own_path});
    try checkVersion();
    settings.loadSystem() catch |err| try complain(switch (err) {
        error.Damaged => tr("Window Maker domain (%s) is corrupted!"),
        error.Unreadable => tr("Could not load global Window Maker domain (%s)."),
    }, .{settings.system_path});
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
