//! Things that nobody needs: icons that jump while a program starts or wants something,
//! and what the dock shows where an icon would go.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const iconpaint = @import("iconpaint.zig");
const present = @import("x11/present.zig");
const stacking = @import("stacking.zig");
const timers = @import("timers.zig");
const xinerama = @import("xinerama.zig");
const zoom = @import("zoom.zig");
const applications = @import("application.zig");
const geometry = @import("geometry.zig");
const icons = @import("icon.zig");
const preferences = @import("preferences.zig");
const windows = @import("window.zig");
const appicons = @import("appicon.zig");
const screens = @import("screen.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;

/// What the icon looks like, but pale.
pub fn wShowGhostIcon(icon: *icons.Icon, window: c.Window) void {
    const image: *c.RImage = iconpaint.wIconRenderPicture(icon) orelse return;
    defer c.RReleaseImage(image);
    c.RClearImage(image, &.{ .red = 0xff, .green = 0xff, .blue = 0xff, .alpha = 200 });
    present.wShowImage(icon.core.*.screen_ptr, window, image);
}

pub fn DoWindowBirth(window: *windows.Window) void {
    if (!@hasDecl(c, "WINDOW_BIRTH_ZOOM")) return;
    const width = cast(c_int, window.frame.*.core.*.width);
    const height = cast(c_int, window.frame.*.core.*.height);
    const x = window.frame_x + @divTrunc(width - @min(width, 20), 2);
    const y = window.frame_y + @divTrunc(height - @min(height, 20), 2);
    zoom.animate(
        window.screen_ptr,
        .{ .x = x, .y = y, .width = 1, .height = 1 },
        .{ .x = window.frame_x, .y = window.frame_y, .width = width, .height = height },
    );
}

// Icons that jump

const Direction = enum { right, left, down, up };

const Bounce = struct {
    application: *applications.Application,
    direction: Direction,
    timer: timers.Timer = 0,
    /// How often it has touched the ground.
    jumps: f64 = 0,
    /// Since the last time.
    ticks: f64 = 0,

    const delay = 40; // ms
    const height = 24.0; // Of the first jump, in pixels
    const seconds = 0.3; // For the first jump
    const damping = 0.6;

    /// How far it is from the ground, for one tick after the other. Null when it is over.
    fn next(bounce: *Bounce) ?c_int {
        const ticks_up = seconds * 1000.0 / @as(comptime_float, delay) / 2.0;
        while (true) {
            const top = height * std.math.pow(f64, damping, bounce.jumps);
            if (top <= 3) return null;
            const root = @sqrt(top);
            const x = @sqrt(height) / ticks_up * bounce.ticks - root;
            if (x <= root) {
                bounce.ticks += 1;
                return @trunc(top - x * x);
            }
            bounce.jumps += 1;
            bounce.ticks = 0;
        }
    }
};

pub fn wAppBounce(application: *applications.Application) void {
    if (preferences.no_animations != 0 or preferences.do_not_make_appicons_bounce != 0) return;
    if (application.flags.bouncing) return;
    const app_icon: *appicons.AppIcon = application.app_icon orelse return;

    // It stays until the icon has come to rest
    application.refcount += 1;
    application.flags.bouncing = true;
    const bounce = gpa.create(Bounce) catch common.oom();
    bounce.* = .{ .application = application, .direction = directionOf(app_icon) };
    bounce.timer = timers.repeat(Bounce.delay, bounce, move);
}

fn move(bounce: *Bounce) void {
    const application = bounce.application;
    const app_icon: *appicons.AppIcon = application.app_icon orelse return;
    const core = app_icon.icon.*.core;
    const x = app_icon.x_pos;
    const y = app_icon.y_pos;

    // If we are the last one that needs it, the program has ended
    if (application.refcount > 1) {
        if (preferences.raise_appicons_when_bouncing != 0) cores.wCoreRaise(core);
        if (bounce.next()) |offset| return switch (bounce.direction) {
            .right => cores.wCoreMove(core, x + offset, y),
            .left => cores.wCoreMove(core, x - offset, y),
            .down => cores.wCoreMove(core, x, y + offset),
            .up => cores.wCoreMove(core, x, y - offset),
        };
    }

    cores.wCoreMove(core, x, y);
    stacking.CommitStackingForWindow(core);
    application.flags.bouncing = false;
    timers.stop(&bounce.timer);
    applications.wApplicationDestroy(application);
    gpa.destroy(bounce);
}

/// Away from the nearest edge of the monitor. In a dock, away from the dock.
fn directionOf(app_icon: *appicons.AppIcon) Direction {
    const screen: *screens.Screen = app_icon.icon.*.core.*.screen_ptr;
    const size = 64;
    const place: geometry.Rect = .{
        .pos = .{ .x = app_icon.x_pos, .y = app_icon.y_pos },
        .size = .{ .width = size, .height = size },
    };
    const monitor = xinerama.wGetRectForHead(screen, xinerama.wGetHeadForRect(screen, place));
    const left = place.pos.x - monitor.pos.x;
    const right = cast(c_int, monitor.size.width) - left - size;
    const top = place.pos.y - monitor.pos.y;
    const bottom = cast(c_int, monitor.size.height) - top - size;

    const column = @abs(app_icon.xindex);
    const row = @abs(app_icon.yindex);
    const sideways = if (app_icon.dock != null and column != row) column < row else @min(left, right) < @min(top, bottom);
    if (sideways) return if (left < right) .right else .left;
    return if (top < bottom) .down else .up;
}

// Icons that jump until somebody looks

const urgent_delay = 3000; // ms

pub fn wAppBounceWhileUrgent(maybe: ?*applications.Application) void {
    const application = maybe orelse return;
    if (!isUrgent(application)) return timers.stop(&application.urgent_bounce_timer);
    if (application.urgent_bounce_timer != 0) return;
    application.urgent_bounce_timer = timers.repeat(urgent_delay, application, stillUrgent);
    stillUrgent(application);
}

fn stillUrgent(application: *applications.Application) void {
    if (!isUrgent(application)) return timers.stop(&application.urgent_bounce_timer);
    if (preferences.bounce_appicons_when_urgent != 0) wAppBounce(application);
}

fn isUrgent(application: *applications.Application) bool {
    const leader: *windows.Window = application.main_window_desc orelse {
        common.warning(@src(), "group leader not found for window group", .{});
        return false;
    };
    var next: ?*windows.Window = leader.screen_ptr.*.focused_window;
    while (next) |window| : (next = window.prev) {
        if (window.main_window == application.main_window and window.flags.urgent) return true;
    }
    return false;
}
