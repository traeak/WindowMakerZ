//! Moves windows step by step, so that one can see where they go.

const std = @import("std");
const common = @import("common.zig");
const events = @import("x11/events.zig");
const preferences = @import("preferences.zig");
const present = @import("x11/present.zig");
const cast = common.cast;
const c = common.c;

const Speed = struct {
    /// Milliseconds after each step.
    delay: c_uint,
    /// The shortest step.
    least: f32,
    /// How many steps of this length it would take. They become shorter on the way.
    slowdown: f32,
};

const speeds: std.EnumArray(preferences.Speed, Speed) = .init(.{
    .ultra_fast = .{ .delay = c.ICON_SLIDE_DELAY_UF, .least = c.ICON_SLIDE_STEPS_UF, .slowdown = c.ICON_SLIDE_SLOWDOWN_UF },
    .fast = .{ .delay = c.ICON_SLIDE_DELAY_F, .least = c.ICON_SLIDE_STEPS_F, .slowdown = c.ICON_SLIDE_SLOWDOWN_F },
    .medium = .{ .delay = c.ICON_SLIDE_DELAY_M, .least = c.ICON_SLIDE_STEPS_M, .slowdown = c.ICON_SLIDE_SLOWDOWN_M },
    .slow = .{ .delay = c.ICON_SLIDE_DELAY_S, .least = c.ICON_SLIDE_STEPS_S, .slowdown = c.ICON_SLIDE_SLOWDOWN_S },
    .ultra_slow = .{ .delay = c.ICON_SLIDE_DELAY_US, .least = c.ICON_SLIDE_STEPS_US, .slowdown = c.ICON_SLIDE_SLOWDOWN_US },
});

pub fn move_window(window: c.Window, from_x: c_int, from_y: c_int, to_x: c_int, to_y: c_int) void {
    if (@hasDecl(c, "USE_ANIMATIONS") and !preferences.no_animations) {
        slide_windows(&.{window}, 1, from_x, from_y, to_x, to_y);
    } else {
        present.wMoveWindow(window, to_x, to_y);
    }
}

pub fn slide_window(window: c.Window, from_x: c_int, from_y: c_int, to_x: c_int, to_y: c_int) void {
    slide_windows(&.{window}, 1, from_x, from_y, to_x, to_y);
}

/// The places are those of the first window. The others are in a row on its right, with the
/// width of an icon each.
pub fn slide_windows(windows: [*]const c.Window, count: c_int, from_x: c_int, from_y: c_int, to_x: c_int, to_y: c_int) void {
    const row = windows[0..cast(usize, count)];
    const start = c.time(null);
    // Must not be known when this is compiled: the result of a division could be another one
    var speed = speeds.get(preferences.icon_slide_speed);
    std.mem.doNotOptimizeAway(&speed);

    const distance_x = to_x -% from_x;
    const distance_y = to_y -% from_y;
    const mostly_x = @abs(distance_x) > @abs(distance_y);
    // Along the longer way, and across
    const along: f32 = @floatFromInt(if (mostly_x) distance_x else distance_y);
    const across: f32 = @floatFromInt(if (mostly_x) distance_y else distance_x);

    var x: f32 = @floatFromInt(from_x);
    var y: f32 = @floatFromInt(from_y);
    var step = atLeast(speed.least, along / speed.slowdown);
    while (whole(x) != to_x or whole(y) != to_y) {
        // The fastest one is there after one step, but the numbers are not exact
        if (step == 0) break;
        const side: f32 = if (along == 0) 0 else step * across / along;
        x = advance(x, if (mostly_x) step else side, to_x);
        y = advance(y, if (mostly_x) side else step, to_y);
        step = atLeast(speed.least, step * (1 - 1 / speed.slowdown));

        moveRow(row, whole(x), whole(y));
        events.wSendRequests();
        common.sleep(@max(1, speed.delay) * 1000);
        if (c.time(null) - start > c.MAX_ANIMATION_TIME) break;
    }
    moveRow(row, to_x, to_y);

    events.wWaitForServer();
    joinExposures();
}

fn moveRow(row: []const c.Window, x: c_int, y: c_int) void {
    var next = x;
    for (row) |window| {
        present.wMoveWindow(window, next, y);
        next +%= preferences.icon_size;
    }
}

fn atLeast(least: f32, step: f32) f32 {
    if (step > 0) return @max(step, least);
    if (step < 0) return @min(step, -least);
    return step;
}

/// But not further than to the end.
fn advance(from: f32, step: f32, end: c_int) f32 {
    const next = from + step;
    const too_far = (step < 0 and whole(next) < end) or (step > 0 and whole(next) > end);
    return if (too_far) @floatFromInt(end) else next;
}

/// Without the fraction.
fn whole(position: f32) c_int {
    return std.math.lossyCast(c_int, position);
}

/// One exposure for each window that was covered is enough.
fn joinExposures() void {
    var event: events.Event = undefined;
    if (!events.wTakeEventOf(c.ExposureMask, c.None, &event)) return;
    var other: events.Event = undefined;
    while (events.wTakeEventOf(c.ExposureMask, event.window, &other)) {}
    joinExposures();

    event.count = 0;
    events.wPutBackEvent(&event);
}
