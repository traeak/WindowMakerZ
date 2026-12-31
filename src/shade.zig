//! Windows that are rolled up, so that only the title bar is left.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const framewin = @import("framewin.zig");
const notifications = @import("notifications.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windows = @import("window.zig");
const x11_client = @import("x11/client.zig");
const c = common.c;
const cast = common.cast;

const Speed = struct { steps: c_int, delay: c_uint };

const speeds: std.EnumArray(preferences.Speed, Speed) = .init(.{
    .ultra_fast = .{ .steps = c.SHADE_STEPS_UF, .delay = c.SHADE_DELAY_UF },
    .fast = .{ .steps = c.SHADE_STEPS_F, .delay = c.SHADE_DELAY_F },
    .medium = .{ .steps = c.SHADE_STEPS_M, .delay = c.SHADE_DELAY_M },
    .slow = .{ .steps = c.SHADE_STEPS_S, .delay = c.SHADE_DELAY_S },
    .ultra_slow = .{ .steps = c.SHADE_STEPS_US, .delay = c.SHADE_DELAY_US },
});

fn changed(window: *windows.Window) void {
    notifications.changed_state.tell(.{ .window = window });
}

/// Handles other events at the end. The window may be gone then.
pub fn wShadeWindow(window: *windows.Window) void {
    if (window.flags.shaded) return;
    const screen: *screens.Screen = window.screen_ptr;
    const frame = window.frame.?;

    x11_client.wClientLower(window);
    if (isAnimated(window) and !screen.flags.startup) rollUp(window);
    window.flags.skip_next_animation = false;
    window.flags.shaded = true;
    window.flags.mapped = false;
    // The program did not do that, so the window is not withdrawn
    x11_client.wClientUnmapQuietly(window);

    framewin.wFrameWindowResize(frame, frame.core.width, frame.top_width - 1);
    window.client.y = @truncate(@as(i64, window.frame_y) - window.client.height + frame.top_width);
    x11_client.wWindowSynthConfigureNotify(window);
    changed(window);

    // Those that came during the animation
    if (@hasDecl(c, "USE_ANIMATIONS") and !screen.flags.startup) events.wHandlePendingEvents();
}

pub fn wUnshadeWindow(window: *windows.Window) void {
    if (!window.flags.shaded) return;
    const frame = window.frame.?;
    window.flags.shaded = false;
    window.flags.mapped = true;
    x11_client.wClientMap(window);

    if (isAnimated(window)) unroll(window);
    window.flags.skip_next_animation = false;
    framewin.wFrameWindowResize(frame, frame.core.width, @intCast(fullHeight(window)));
    window.client.y = window.frame_y + frame.top_width;
    x11_client.wWindowSynthConfigureNotify(window);

    // The program did not have the focus while the window was shaded
    if (window.flags.focused) focus.wSetFocusTo(window.screen_ptr, window);
    changed(window);
}

fn fullHeight(window: *const windows.Window) i64 {
    return @as(i64, window.frame.?.top_width) + window.client.height + window.frame.?.bottom_width;
}

fn isAnimated(window: *const windows.Window) bool {
    return @hasDecl(c, "USE_ANIMATIONS") and !window.flags.skip_next_animation and !preferences.no_animations;
}

fn currentSpeed() Speed {
    return speeds.get(preferences.shade_speed);
}

fn rollUp(window: *windows.Window) void {
    const start = c.time(null);
    const speed = currentSpeed();
    const core = window.frame.?.core;
    const top: c_int = window.frame.?.top_width;
    const width: c_uint = @intCast(core.width);
    var height = core.height;
    const step = @max(1, @divTrunc(height, speed.steps));
    var y = top;
    while (height > top + 1) {
        x11_client.wClientMove(window, 0, y);
        cores.wCoreResize(core, width, @intCast(height));
        events.wSendRequests();
        if (c.time(null) - start > c.MAX_ANIMATION_TIME) break;
        common.sleep(if (speed.delay > 0) speed.delay * 1000 else 10);
        height -= step;
        y -= step;
    }
    x11_client.wClientMove(window, 0, top);
}

fn unroll(window: *windows.Window) void {
    const start = c.time(null);
    const speed = currentSpeed();
    const core = window.frame.?.core;
    const top: c_int = window.frame.?.top_width;
    const width: c_uint = @intCast(core.width);
    const end = fullHeight(window);
    var height: c_int = top + window.frame.?.bottom_width;
    var y: c_int = @truncate(@as(i64, top) - window.client.height);
    const step = @max(1, @divTrunc(cast(c_int, @abs(y)), speed.steps));
    x11_client.wClientMove(window, 0, y);
    while (height < end) {
        cores.wCoreResize(core, width, @intCast(height));
        x11_client.wClientMove(window, 0, y);
        events.wSendRequests();
        common.sleep(if (speed.delay > 0) speed.delay * 2000 / 3 else 10);
        height += step;
        y += step;
        if (c.time(null) - start > c.MAX_ANIMATION_TIME) break;
    }
    x11_client.wClientMove(window, 0, top);
}
