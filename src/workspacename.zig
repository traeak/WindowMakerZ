//! Shows the name of a workspace for a moment when it becomes the current one.

const std = @import("std");
const common = @import("common.zig");
const events = @import("x11/events.zig");
const timers = @import("timers.zig");
const c = common.c;
const gpa = common.gpa;
const paint = @import("paint.zig");
const preferences = @import("preferences.zig");
const present = @import("x11/present.zig");
const screens = @import("screen.zig");
const xinerama = @import("xinerama.zig");
const render = @import("render");
const workspaces = @import("workspace.zig");
const workspacesets = @import("workspacesets.zig");
const Canvas = render.Canvas;
const Image = render.Image;

/// The distance from the edge of the screen.
const padding = 32;
/// How much the outline is wider than the text, on each side.
const outline = 2;
const fade_steps = 10;

/// While the name is there, in `workspace_name_data` of the screen.
pub const Fading = struct {
    text: *Image,
    back: *Image,
    steps_left: c_int = fade_steps,
    /// The effect ends then even if the server is too slow for it.
    timeout: i64,

    fn of(screen: *const screens.Screen) ?*Fading {
        return screen.workspace_name_data;
    }

    fn end(screen: *screens.Screen) void {
        const fading = of(screen) orelse return;
        screen.workspace_name_data = null;
        fading.text.release();
        fading.back.release();
        gpa.destroy(fading);
    }
};

pub fn wWorkspaceNameShow(screen: *screens.Screen, workspace: c_int) void {
    if (preferences.workspace_name_display_position == .none or screen.workspaceCount() < 2) return;
    const window = screen.workspace_name;
    if (screen.workspace_name_timer != 0) {
        timers.stop(&screen.workspace_name_timer);
        present.wHidePopup(window);
        events.wSendRequests();
    }
    Fading.end(screen);

    const name = paint.textOf(workspaces.at(screen, workspace).name);
    const font = screen.workspace_name_font.?;
    const w = font.width(name) + 2 * outline;
    const h = font.height + 2 * outline;

    const shape = Image.create(@intCast(w), @intCast(h), .rgba) catch return;
    defer shape.release();
    @memset(shape.bytes(), 0);
    for (0..2 * outline + 1) |x| for (0..2 * outline + 1) |y| {
        Canvas.init(shape).text(font, @intCast(x), @intCast(y), name, paint.white);
    };
    const text = Image.create(@intCast(w), @intCast(h), .rgb) catch return;
    text.fill(paint.black);
    Canvas.init(text).text(font, outline, outline, name, paint.white);

    const x, const y = placeFor(screen, workspaces.at(screen, workspace).set, w, h);
    present.putAt(window, .{ .x = x, .y = y, .w = w, .h = h });
    present.setShape(window, shape, 127);
    present.setBackground(screen.rcontext.?, window, text);
    const back = grab(screen, x, y, text);
    present.raise(window);
    events.wSendRequests();

    if (back) |image| {
        const fading = gpa.create(Fading) catch common.oom();
        fading.* = .{
            .text = text,
            .back = image,
            .timeout = seconds() + 2 + (c.WORKSPACE_NAME_DELAY + c.WORKSPACE_NAME_FADE_DELAY * fade_steps) / 1000,
        };
        screen.workspace_name_data = fading;
        callLater(screen, c.WORKSPACE_NAME_DELAY);
    } else {
        // It stays as long, but disappears at once
        text.release();
        callLater(screen, c.WORKSPACE_NAME_DELAY + c.WORKSPACE_NAME_FADE_DELAY * fade_steps);
    }
}

fn seconds() i64 {
    var now: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &now);
    return now.sec;
}

fn callLater(screen: *screens.Screen, delay: c_int) void {
    screen.workspace_name_timer = timers.start(delay, screen, fade);
}

/// On the monitor of the workspace, or on that with the pointer if they share them.
fn placeFor(screen: *screens.Screen, set: *const workspacesets.Set, w: i32, h: i32) struct { i32, i32 } {
    const position = preferences.workspace_name_display_position;
    const own = if (workspacesets.areSeveral(screen)) set.head else null;
    const head = xinerama.wGetRectForHead(screen, own orelse xinerama.wGetHeadForPointerLocation(screen));
    const center_x = head.pos.x + @divTrunc(@as(i32, @intCast(head.size.width)) - w, 2);
    const center_y = head.pos.y + @divTrunc(@as(i32, @intCast(head.size.height)) - h, 2);
    const left = head.pos.x + padding;
    const top = head.pos.y + padding;
    const right = head.pos.x + @as(i32, @intCast(head.size.width)) - w - padding;
    const bottom = head.pos.y + @as(i32, @intCast(head.size.height)) - h - padding;
    return switch (position) {
        .top => .{ center_x, top },
        .bottom => .{ center_x, bottom },
        .top_left => .{ left, top },
        .top_right => .{ right, top },
        .bottom_left => .{ left, bottom },
        .bottom_right => .{ right, bottom },
        else => .{ center_x, center_y },
    };
}

/// What is on the screen there, if all of it is inside.
fn grab(screen: *screens.Screen, x: i32, y: i32, size: *const Image) ?*Image {
    if (x < 0 or y < 0 or x + size.width > screen.scr_width or y + size.height > screen.scr_height) return null;
    return @ptrCast(present.wGrabArea(screen, screen.root_win, x, y, size.width, size.height));
}

fn fade(screen: *screens.Screen) void {
    screen.workspace_name_timer = 0;
    const fading = Fading.of(screen);
    if (fading == null or fading.?.steps_left == 0 or seconds() > fading.?.timeout) {
        present.wHidePopup(screen.workspace_name);
        return Fading.end(screen);
    }
    const current = fading.?;
    callLater(screen, c.WORKSPACE_NAME_FADE_DELAY);
    const image = current.back.clone() catch return;
    defer image.release();
    c.RCombineImagesWithOpaqueness(@ptrCast(image), @ptrCast(current.text), @divTrunc(current.steps_left * 255, fade_steps));
    present.setBackground(screen.rcontext.?, screen.workspace_name, image);
    events.wSendRequests();
    current.steps_left -= 1;
}
