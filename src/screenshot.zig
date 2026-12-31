//! Screenshots: of the screen, a window, or an area that the user marks. A small copy
//! slides away afterwards to show that it worked.

const std = @import("std");
const common = @import("common.zig");
const cursors = @import("x11/cursors.zig");
const events = @import("x11/events.zig");
const input = @import("x11/input.zig");
const keyboard = @import("x11/keyboard.zig");
const outline = @import("x11/outline.zig");
const preferences = @import("preferences.zig");
const present = @import("x11/present.zig");
const screens = @import("screen.zig");
const slide = @import("slide.zig");
const paths = @import("base").paths;
const timers = @import("timers.zig");
const windows = @import("window.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;

/// What the picture shows.
pub const subject = struct {
    pub const screen: c_int = 1;
    pub const window: c_int = 2;
    pub const part: c_int = 3;
};

/// With several screenshots in one second, or a name without the time.
const most_with_same_name = 600;

/// The mode is one of `subject`.
pub fn ScreenCapture(screen: *screens.Screen, mode: c_int) void {
    const path = choosePath() orelse return;
    defer gpa.free(path);
    const image = switch (mode) {
        subject.window => focusedWindow(screen),
        subject.part => markedArea(screen),
        else => present.wGrabAll(screen, screen.root_win, c.None),
    } orelse return;
    defer c.RReleaseImage(image);

    if (c.RSaveTitledImage(image, path, "png", "Screenshot from Window Maker") == 0) return;
    const small = c.RSmoothScaleImage(image, @intCast(@divTrunc(screen.scr_width, 10)), @intCast(@divTrunc(screen.scr_height, 10))) orelse return;
    defer c.RReleaseImage(small);
    showPreview(screen, small);
}

/// For a new file. Null after a message if that is not possible.
fn choosePath() ?[:0]u8 {
    const directory = std.fmt.allocPrintSentinel(gpa, "{s}/Screenshots", .{paths.userState()}, 0) catch common.oom();
    defer gpa.free(directory);
    // Creates only the directory above, which may be missing in the first session
    _ = paths.createDirectoryOf(directory);
    if (std.c.mkdir(directory, 0o700) == -1) {
        const failure = std.c._errno().*;
        if (failure != @backingInt(std.c.E.EXIST)) {
            common.err(@src(), tr("Unable to create screenshot directory: %s"), .{c.strerror(failure)});
            return null;
        }
    }

    var buffer: [240]u8 = undefined;
    const name = nameOfNow(&buffer) orelse {
        common.err(@src(), tr("The screenshot filename template gives no name, or one that is too long"), .{});
        return null;
    };
    if (std.mem.findScalar(u8, name, '/') != null) {
        common.err(@src(), tr("Unsafe screenshot filename template, it should not contain a path separator"), .{});
        return null;
    }

    for (0..most_with_same_name) |i| {
        const path = (if (i == 0)
            std.fmt.allocPrintSentinel(gpa, "{s}/{s}.png", .{ directory, name }, 0)
        else
            std.fmt.allocPrintSentinel(gpa, "{s}/{s}_{d}.png", .{ directory, name, i }, 0)) catch common.oom();
        if (std.c.access(path, std.c.F_OK) != 0) return path;
        gpa.free(path);
    }
    common.err(@src(), tr("Could not generate a free screenshot filename"), .{});
    return null;
}

/// Without the file type.
fn nameOfNow(buffer: []u8) ?[]const u8 {
    const template = preferences.screenshot_filename_template.?;
    if (template[0] == 0) return "";
    const now = c.time(null);
    const length = c.strftime(buffer.ptr, buffer.len, template, c.localtime(&now));
    return if (length > 0) buffer[0..length] else null;
}

/// Without its frame.
fn focusedWindow(screen: *const screens.Screen) ?*c.RImage {
    const window: *const windows.Window = screen.focused_window orelse return null;
    if (window.flags.shaded) return null;
    // It has WM_TAKE_FOCUS. Then we can also get what is outside of the screen
    if (window.focus_mode == .locally_active or window.focus_mode == .globally_active) return present.wGrabAll(screen, window.client_win, c.None);

    const place = window.client;
    const left = @max(place.x, 0);
    const top = @max(place.y, 0);
    const right = @min(place.x +% @as(c_int, @bitCast(place.width)), screen.scr_width);
    const bottom = @min(place.y +% @as(c_int, @bitCast(place.height)), screen.scr_height);
    return present.wGrabArea(screen, screen.root_win, left, top, right -% left, bottom -% top);
}

const Area = struct {
    x: c_int,
    y: c_int,
    w: c_int,
    h: c_int,

    fn between(x1: c_int, y1: c_int, x2: c_int, y2: c_int) Area {
        return .{ .x = @min(x1, x2), .y = @min(y1, y2), .w = @intCast(@abs(x2 - x1)), .h = @intCast(@abs(y2 - y1)) };
    }

    fn toggle(area: Area, screen: *const screens.Screen) void {
        outline.wToggleRectangle(screen, area.x, area.y, area.w, area.h);
    }
};

/// Null if the user has changed their mind.
fn markedArea(screen: *screens.Screen) ?*c.RImage {
    if (input.wGrabPointer(screen.root_win, c.False, input.drag_events, cursors.shapes.capture) == 0) return null;
    input.wGrabKeyboard(screen.root_win, c.False);
    // Nothing may change below the outline
    input.wGrabServer();
    const marked = mark(screen);
    input.wUngrabServer();
    input.wUngrabKeyboard();
    input.wUngrabPointer();

    const area = marked orelse return null;
    if (area.w == 0 or area.h == 0) return null;
    return present.wGrabArea(screen, screen.root_win, area.x, area.y, area.w, area.h);
}

/// Follows the pointer until the button is released.
fn mark(screen: *const screens.Screen) ?Area {
    var start: ?struct { x: c_int, y: c_int } = null;
    var shown: ?Area = null;
    defer if (shown) |area| area.toggle(screen);
    while (true) {
        var event: events.Event = undefined;
        events.wWaitForEvent(c.ButtonReleaseMask | c.PointerMotionMask | c.ButtonPressMask | c.KeyPressMask, &event);
        switch (event.type) {
            c.ButtonPress => if (event.button == c.Button1) {
                start = .{ .x = event.x_root, .y = event.y_root };
            },
            c.ButtonRelease => if (event.button == c.Button1) return shown,
            c.MotionNotify => {
                // It may be from before the pointer was ours
                const from = start orelse continue;
                if (shown) |area| area.toggle(screen);
                shown = .between(from.x, from.y, event.x_root, event.y_root);
                shown.?.toggle(screen);
            },
            c.KeyPress => if (keyboard.wKeysymOf(@intCast(event.keycode)) == c.XK_Escape) return null,
            else => events.wHandleEvent(&event),
        }
    }
}

/// In the lower right corner.
fn previewPlace(screen: *const screens.Screen) Area {
    const margin = 20;
    const w = @divTrunc(screen.scr_width, 10);
    const h = @divTrunc(screen.scr_height, 10);
    return .{ .x = screen.scr_width - w - margin, .y = screen.scr_height - h - margin, .w = w, .h = h };
}

/// The small copy, in `screenshot_preview` of the screen while it is shown.
pub const Preview = struct {
    window: c.Window,
    until: c.time_t,
};

fn showPreview(screen: *screens.Screen, image: *c.RImage) void {
    // The one of a screenshot shortly before may still be there
    const old = screen.screenshot_preview;
    const window = if (old) |preview| preview.window else present.wCreatePopup(screen, screen.frame_border_width, .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 });
    const place = previewPlace(screen);
    present.wShowImage(screen, window, image);
    present.wShowPopup(window, place.x, place.y, place.w, place.h);
    events.wSendRequests();

    if (old == null) wait(screen);
    screen.screenshot_preview = .{ .window = window, .until = c.time(null) + 2 };
}

fn wait(screen: *screens.Screen) void {
    _ = timers.start(c.WORKSPACE_NAME_FADE_DELAY, screen, hidePreview);
}

fn hidePreview(screen: *screens.Screen) void {
    const preview = screen.screenshot_preview.?;
    if (c.time(null) < preview.until) return wait(screen);
    const place = previewPlace(screen);
    slide.slide_window(preview.window, place.x, place.y, place.x + place.w, place.y);
    present.wHidePopup(preview.window);
    present.wDestroyPopup(preview.window);
    screen.screenshot_preview = null;
}
