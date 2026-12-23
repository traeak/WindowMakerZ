//! Shows the name of a workspace for a moment when it becomes the current one.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const fonts = @import("fonts.zig");
const paint = @import("paint.zig");
const present = @import("present.zig");
const render = @import("render");
const Canvas = render.Canvas;
const Image = render.Image;

/// The distance from the edge of the screen.
const padding = 32;
/// How much the outline is wider than the text, on each side.
const outline = 2;
const fade_steps = 10;

/// While the name is there, in `workspace_name_data` of the screen.
const Fading = struct {
    text: *Image,
    back: *Image,
    steps_left: c_int = fade_steps,
    /// The effect ends then even if the server is too slow for it.
    timeout: i64,

    fn of(screen: *const c.WScreen) ?*Fading {
        return @ptrCast(@alignCast(screen.workspace_name_data));
    }

    fn end(screen: *c.WScreen) void {
        const fading = of(screen) orelse return;
        screen.workspace_name_data = null;
        fading.text.release();
        fading.back.release();
        gpa.destroy(fading);
    }
};

export fn wWorkspaceNameShow(screen: *c.WScreen, workspace: c_int) void {
    if (c.wPreferences.workspace_name_display_position == c.WD_NONE or screen.workspace_count < 2) return;
    const window = screen.workspace_name;
    if (screen.workspace_name_timer != null) {
        c.WMDeleteTimerHandler(screen.workspace_name_timer);
        screen.workspace_name_timer = null;
        _ = c.XUnmapWindow(c.dpy, window);
        _ = c.XFlush(c.dpy);
    }
    Fading.end(screen);

    const name = paint.textOf(screen.workspaces[@intCast(workspace)].*.name);
    const font = fonts.get(screen.workspace_name_font);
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

    const x, const y = placeFor(screen, w, h);
    _ = c.XMoveResizeWindow(c.dpy, window, x, y, @intCast(w), @intCast(h));
    present.setShape(window, shape, 127);
    present.setBackground(screen.rcontext.?, window, text);
    const back = grab(screen, x, y, text);
    _ = c.XMapRaised(c.dpy, window);
    _ = c.XFlush(c.dpy);

    if (back) |image| {
        const fading = gpa.create(Fading) catch common.oom();
        fading.* = .{
            .text = text,
            .back = image,
            .timeout = seconds() + 2 + (c.WORKSPACE_NAME_DELAY + c.WORKSPACE_NAME_FADE_DELAY * fade_steps) / 1000,
        };
        screen.workspace_name_data = @ptrCast(fading);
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

fn callLater(screen: *c.WScreen, delay: c_int) void {
    screen.workspace_name_timer = c.WMAddTimerHandler(delay, fade, screen);
}

fn placeFor(screen: *c.WScreen, w: i32, h: i32) struct { i32, i32 } {
    const position = c.wPreferences.workspace_name_display_position;
    const head = c.wGetRectForHead(screen, c.wGetHeadForPointerLocation(screen));
    const center_x = head.pos.x + @divTrunc(@as(i32, @intCast(head.size.width)) - w, 2);
    const center_y = head.pos.y + @divTrunc(@as(i32, @intCast(head.size.height)) - h, 2);
    const right = screen.scr_width - w - padding;
    const bottom = screen.scr_height - h - padding;
    return switch (position) {
        c.WD_TOP => .{ center_x, padding },
        c.WD_BOTTOM => .{ center_x, bottom },
        c.WD_TOPLEFT => .{ padding, padding },
        c.WD_TOPRIGHT => .{ right, padding },
        c.WD_BOTTOMLEFT => .{ padding, bottom },
        c.WD_BOTTOMRIGHT => .{ right, bottom },
        else => .{ center_x, center_y },
    };
}

/// What is on the screen there, if all of it is inside.
fn grab(screen: *c.WScreen, x: i32, y: i32, size: *const Image) ?*Image {
    if (x < 0 or y < 0 or x + size.width > screen.scr_width or y + size.height > screen.scr_height) return null;
    const contents: *c.RXImage = c.RGetXImage(screen.rcontext, screen.root_win, x, y, @intCast(size.width), @intCast(size.height)) orelse return null;
    defer c.RDestroyXImage(screen.rcontext, contents);
    return @ptrCast(c.RCreateImageFromXImage(screen.rcontext, contents.image, null));
}

fn fade(data: ?*anyopaque) callconv(.c) void {
    const screen: *c.WScreen = @ptrCast(@alignCast(data));
    screen.workspace_name_timer = null;
    const fading = Fading.of(screen);
    if (fading == null or fading.?.steps_left == 0 or seconds() > fading.?.timeout) {
        _ = c.XUnmapWindow(c.dpy, screen.workspace_name);
        return Fading.end(screen);
    }
    const current = fading.?;
    callLater(screen, c.WORKSPACE_NAME_FADE_DELAY);
    const image = current.back.clone() catch return;
    defer image.release();
    c.RCombineImagesWithOpaqueness(@ptrCast(image), @ptrCast(current.text), @divTrunc(current.steps_left * 255, fade_steps));
    present.setBackground(screen.rcontext.?, screen.workspace_name, image);
    _ = c.XFlush(c.dpy);
    current.steps_left -= 1;
}
