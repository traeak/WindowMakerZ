//! The outline that goes from a window to its icon and back.

const std = @import("std");
const common = @import("common.zig");
const events = @import("x11/events.zig");
const geometry = @import("geometry.zig");
const input = @import("x11/input.zig");
const outline = @import("x11/outline.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const c = common.c;
const cast = common.cast;

extern "c" fn atan2f(y: f32, x: f32) f32;
extern "c" fn rand() c_int;

/// A rectangle, or how much it changes with each step.
const Box = struct {
    x: f32,
    y: f32,
    width: f32,
    height: f32,

    fn of(x: c_int, y: c_int, width: c_int, height: c_int) Box {
        return .{ .x = @floatFromInt(x), .y = @floatFromInt(y), .width = @floatFromInt(width), .height = @floatFromInt(height) };
    }

    fn plus(box: Box, step: Box) Box {
        return .{
            .x = box.x + step.x,
            .y = box.y + step.y,
            .width = box.width + step.width,
            .height = box.height + step.height,
        };
    }

    fn dividedBy(box: Box, count: f32) Box {
        return .{ .x = box.x / count, .y = box.y / count, .width = box.width / count, .height = box.height / count };
    }
};

pub const Rect = struct { x: c_int, y: c_int, width: c_int, height: c_int };

/// In the style that the user likes.
pub fn animate(screen: *screens.Screen, from: Rect, to: Rect) void {
    const chosen: c_int = preferences.iconification_style;
    const style = if (chosen == preferences.iconification.random) @mod(rand(), 3) else chosen;
    switch (style) {
        preferences.iconification.none => {},
        preferences.iconification.twist => turn(screen, centered(from), centered(to), .{
            .steps = c.MINIATURIZE_ANIMATION_STEPS_T,
            .frames = c.MINIATURIZE_ANIMATION_FRAMES_T,
            .turns = c.MINIATURIZE_ANIMATION_TWIST_T,
            .delay = c.MINIATURIZE_ANIMATION_DELAY_T,
        }, twisted),
        preferences.iconification.flip => turn(screen, from, to, .{
            .steps = c.MINIATURIZE_ANIMATION_STEPS_F,
            .frames = c.MINIATURIZE_ANIMATION_FRAMES_F,
            .turns = c.MINIATURIZE_ANIMATION_TWIST_F,
            .delay = c.MINIATURIZE_ANIMATION_DELAY_F,
        }, flipped),
        else => zoom(screen, from, to),
    }
}

fn whole(number: f32) c_int {
    return @trunc(number);
}

fn between(from: Rect, to: Rect) Box {
    return .of(to.x - from.x, to.y - from.y, to.width - from.width, to.height - from.height);
}

const Turn = struct { steps: comptime_float, frames: comptime_float, turns: comptime_float, delay: c_uint };

fn turn(
    screen: *screens.Screen,
    from: Rect,
    to: Rect,
    comptime how: Turn,
    comptime corners: fn (Box, f32) [4]geometry.Point,
) void {
    const step = between(from, to).dividedBy(how.steps);
    const last: f32 = @floatCast(2 * std.math.pi * how.turns);
    const each = last / how.frames;
    var box: Box = .of(from.x, from.y, from.width, from.height);
    var angle: f32 = 0;
    while (true) : (angle += each) {
        angle = @min(angle, last);
        const points = corners(box, angle);
        input.wGrabServer();
        outline.wTogglePolygon(screen, &points);
        events.wSendRequests();
        common.sleep(how.delay);
        outline.wTogglePolygon(screen, &points);
        input.wUngrabServer();
        box = box.plus(step);
        if (angle >= last) break;
    }
    events.wSendRequests();
}

/// Then x and y are those of the middle.
fn centered(rect: Rect) Rect {
    return .{
        .x = rect.x + @divTrunc(rect.width, 2),
        .y = rect.y + @divTrunc(rect.height, 2),
        .width = rect.width,
        .height = rect.height,
    };
}

/// Around the middle, like a wheel.
fn twisted(box: Box, angle: f32) [4]geometry.Point {
    const diagonal = atan2f(box.height, box.width);
    const half_width = box.width / 2;
    const half_height = box.height / 2;
    const radius = @sqrt(half_width * half_width + half_height * half_height);
    var points: [4]geometry.Point = undefined;
    const pi: f32 = @floatCast(@as(f64, std.math.pi));
    for (&points, [_]f32{ angle - diagonal, angle + diagonal, angle - diagonal + pi, angle + diagonal + pi }) |*point, at| {
        point.* = .{ .x = whole(box.x + @cos(at) * radius), .y = whole(box.y + @sin(at) * radius) };
    }
    return points;
}

/// Around the horizontal line in the middle, seen from the front.
fn flipped(box: Box, angle: f32) [4]geometry.Point {
    const dx = box.width / 10 - box.width / 5 * @sin(angle);
    const dy = box.height / 2 * @cos(angle);
    const middle = box.y + box.height / 2;
    const top = whole(middle - dy);
    const bottom = whole(middle + dy);
    return .{
        .{ .x = whole(box.x + dx), .y = top },
        .{ .x = whole(box.x + box.width - dx), .y = top },
        .{ .x = whole(box.x + box.width + dx), .y = bottom },
        .{ .x = whole(box.x - dx), .y = bottom },
    };
}

/// Straight, with some that follow the first one.
fn zoom(screen: *screens.Screen, from: Rect, to: Rect) void {
    const steps = c.MINIATURIZE_ANIMATION_STEPS_Z;
    const step = between(from, to).dividedBy(steps);
    var boxes: [c.MINIATURIZE_ANIMATION_FRAMES_Z]Box = @splat(.of(from.x, from.y, from.width, from.height));
    input.wGrabServer();
    defer input.wUngrabServer();
    for (0..steps + 1) |_| {
        for (boxes) |box| toggle(screen, box);
        events.wSendRequests();
        common.sleep(c.MINIATURIZE_ANIMATION_DELAY_Z);
        for (boxes) |box| toggle(screen, box);
        @memmove(boxes[0 .. boxes.len - 1], boxes[1..]);
        boxes[boxes.len - 1] = boxes[boxes.len - 1].plus(step);
    }
}

fn toggle(screen: *screens.Screen, box: Box) void {
    outline.wToggleRectangle(screen, whole(box.x), whole(box.y), whole(box.width), whole(box.height));
}
