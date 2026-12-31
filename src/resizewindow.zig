//! Resizing windows with the mouse.

const common = @import("common.zig");
const cores = @import("x11/window.zig");
const cursors = @import("x11/cursors.zig");
const c = common.c;
const drag = @import("dragdisplay.zig");
const events = @import("x11/events.zig");
const ewmh = @import("ewmh.zig");
const framewin = @import("framewin.zig");
const geometryview = @import("geometryview.zig");
const input = @import("x11/input.zig");
const Pace = @import("x11/pace.zig").Pace;
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const Rect = @import("freespace.zig").Rect;
const selectwindows = @import("selectwindows.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const x11_client = @import("x11/client.zig");

/// The edges that move.
const Sides = struct {
    left: bool = false,
    right: bool = false,
    up: bool = false,
    down: bool = false,

    /// What a program has asked for with _NET_WM_MOVERESIZE.
    fn wanted(direction: c_int) Sides {
        return switch (direction) {
            ewmh.moveresize.size_top => .{ .up = true },
            ewmh.moveresize.size_bottom => .{ .down = true },
            ewmh.moveresize.size_left => .{ .left = true },
            ewmh.moveresize.size_right => .{ .right = true },
            ewmh.moveresize.size_topleft => .{ .up = true, .left = true },
            ewmh.moveresize.size_topright => .{ .up = true, .right = true },
            ewmh.moveresize.size_bottomleft => .{ .down = true, .left = true },
            ewmh.moveresize.size_bottomright => .{ .down = true, .right = true },
            else => .{},
        };
    }

    /// For a click at this place inside of the window. In the middle third of the width only
    /// the height changes, and the other way round.
    fn nearest(window: *const windows.Window, x: c_int, y: c_int) Sides {
        const w = window.client.width;
        const h = window.client.height;
        if (isInMiddle(@abs(x), w)) return .{ .up = @abs(y) < h / 2, .down = @abs(y) >= h / 2 };
        const left = @abs(x) < w / 2;
        if (isInMiddle(@abs(y), h)) return .{ .left = left, .right = !left };
        return .{ .left = left, .right = !left, .up = @abs(y) < h / 2, .down = @abs(y) >= h / 2 };
    }

    fn isInMiddle(place: c_uint, size: c_uint) bool {
        const half_third = size / 3 / 2;
        return place > size / 2 - half_third and place < size / 2 +| half_third;
    }

    /// For a click on the resize bar.
    fn ofResizebar(window: *const windows.Window, x: c_int, only_width: bool) Sides {
        const width = window.frame.?.core.width - 1;
        const corner = window.frame.?.resizebar_corner_width;
        // It may be too narrow for a middle part
        if (@as(c_int, corner) * 2 >= width) return .{ .left = x < corner, .right = x >= corner, .down = !only_width };
        if (x > corner and x < width - corner) return .{ .down = true };
        return .{ .left = x < corner, .right = x >= corner, .down = !only_width };
    }

    fn cursor(sides: Sides) ?cursors.Shape {
        if (sides.up and sides.left) return cursors.shapes.resize_top_left;
        if (sides.up and sides.right) return cursors.shapes.resize_top_right;
        if (sides.down and sides.left) return cursors.shapes.resize_bottom_left;
        if (sides.down and sides.right) return cursors.shapes.resize_bottom_right;
        if (sides.up or sides.down) return cursors.shapes.resize_vertically;
        if (sides.left or sides.right) return cursors.shapes.resize_horizontally;
        return null;
    }
};

pub fn wMouseResizeWindow(window: *windows.Window, press: *const events.Event) void {
    if (!common.isResizable(window)) return;
    if (window.flags.shaded) return common.warning(@src(), "internal error: tryein", .{});
    selectwindows.unselectAll(window.screen_ptr);

    var resize: Resize = .init(window, press);
    defer resize.pace.stop();
    var event: events.Event = undefined;
    while (true) {
        if (!resize.pace.wait(c.KeyPressMask | c.ButtonMotionMask | c.ButtonReleaseMask |
            c.PointerMotionHintMask | c.ButtonPressMask | c.ExposureMask, &event))
        {
            resize.catchUp();
            continue;
        }
        if (drag.isTooSoon(&event)) continue;
        switch (event.type) {
            c.KeyPress => resize.keyPressed(&event),
            c.MotionNotify => resize.follow(&event),
            c.ButtonPress => {},
            c.ButtonRelease => {
                if (window.asked_drag == null and event.button != press.button) continue;
                if (resize.started) resize.finish();
                if (window.asked_drag != null) {
                    input.wUngrabPointer();
                    window.asked_drag = null;
                }
                return;
            },
            else => events.wHandleEvent(&event),
        }
    }
}

const Resize = struct {
    window: *windows.Window,
    screen: *screens.Screen,
    press: *const events.Event,
    is_opaque: bool,
    started: bool = false,
    sides: Sides,
    /// How fast the program can draw.
    pace: Pace,
    /// The window does not have the last size yet.
    is_late: bool = false,

    /// The height of the title bar and the resize bar.
    bars: i64,
    before: Rect,
    rect: Rect,
    /// The size without the limits that the program has set.
    w: i64,
    h: i64,
    x_root: i64,
    y_root: i64,

    fn init(window: *windows.Window, press: *const events.Event) Resize {
        const rect = drag.rectOf(window);
        const frame: *const framewin.Frame = window.frame.?;
        return .{
            .window = window,
            .screen = window.screen_ptr,
            .press = press,
            .is_opaque = preferences.opaque_resize,
            .sides = if (window.asked_drag) |direction| .wanted(direction) else .{},
            .pace = if (preferences.opaque_resize) .start(window) else .{ .window = window },
            .bars = @as(i64, frame.top_width) + frame.bottom_width,
            .before = rect,
            .rect = rect,
            .w = rect.w,
            .h = rect.h,
            .x_root = press.x_root,
            .y_root = press.y_root,
        };
    }

    /// Draws or removes the outline.
    fn toggle(resize: *const Resize) void {
        if (!resize.is_opaque) drag.toggleOutline(resize.window, resize.rect);
    }

    fn showSize(resize: *const Resize) void {
        drag.showSize(resize.window, resize.rect, resize.sides.left);
    }

    fn keyPressed(resize: *Resize, event: *const events.Event) void {
        resize.showSize();
        if (!resize.is_opaque and resize.started and drag.isShift(event)) {
            resize.toggle();
            drag.cycleSize(resize.window, resize.rect, resize.sides.left);
            resize.toggle();
        }
        resize.showSize();
    }

    fn follow(resize: *Resize, event: *events.Event) void {
        const old = resize.rect;
        if (resize.started) {
            while (events.wTakeEventOf(c.ButtonMotionMask, c.None, event)) {}
            resize.update(event);
        } else if (@abs(resize.x_root - event.x_root) >= c.MOVE_THRESHOLD or @abs(resize.y_root - event.y_root) >= c.MOVE_THRESHOLD) {
            resize.start(event);
        } else return;

        const rect = resize.rect;
        if (!resize.is_opaque) drag.toggleOutline(resize.window, old);
        if (preferences.size_display == .floating) resize.centerDisplay();
        resize.toggle();
        if (rect.w != old.w or rect.h != old.h) {
            if (preferences.size_display == .line) drag.showSize(resize.window, old, resize.sides.left);
            resize.showSize();
        }
        if (resize.is_opaque) {
            resize.showSize();
            input.wUngrabServer();
            resize.centerDisplay();
            resize.is_late = resize.pace.is_drawing;
            if (!resize.is_late) resize.configureInPace();
            resize.showSize();
        }
    }

    /// The program is done with the size before.
    fn catchUp(resize: *Resize) void {
        if (!resize.is_late) return;
        resize.is_late = false;
        resize.showSize();
        resize.configureInPace();
        resize.showSize();
    }

    fn configureInPace(resize: *Resize) void {
        const client = resize.window.client;
        if (resize.rect.w != client.width or resize.rect.h - resize.bars != client.height) resize.pace.announce();
        resize.configure();
    }

    fn centerDisplay(resize: *const Resize) void {
        const rect = resize.rect;
        drag.centerDisplay(resize.screen, rect.x + @divTrunc(rect.w, 2), rect.y + @divTrunc(rect.h, 2));
    }

    fn configure(resize: *const Resize) void {
        const rect = resize.rect;
        windowplace.wWindowConfigure(resize.window, drag.int(rect.x), drag.int(rect.y), drag.int(rect.w), drag.int(rect.h - resize.bars));
    }

    fn start(resize: *Resize, event: *const events.Event) void {
        const window = resize.window;
        // Or else the program has chosen them
        if (window.asked_drag == null) {
            var x: c_int = undefined;
            var y: c_int = undefined;
            cores.wCoreFromScreen(window.frame.?.core, resize.press.x_root, resize.press.y_root, &x, &y);
            const resizebar: ?*const cores.Core = window.frame.?.resizebar;
            if (resizebar != null and resize.press.window == resizebar.?.window) {
                const only_width = resize.press.state & c.ShiftMask != 0 or @abs(resize.y_root - event.y_root) < c.HRESIZE_THRESHOLD;
                resize.sides = .ofResizebar(window, x, only_width);
            } else {
                resize.sides = .nearest(window, x, y);
            }
        }
        if (resize.sides.cursor()) |cursor| input.wChangeGrabCursor(cursor);
        input.wGrabKeyboard(resize.screen.root_win, false);
        input.wGrabServer();
        drag.startSize(window, resize.rect);
        resize.toggle();
        resize.showSize();
        resize.started = true;
    }

    fn update(resize: *Resize, event: *const events.Event) void {
        const sides = resize.sides;
        const dx = event.x_root - resize.x_root;
        const dy = event.y_root - resize.y_root;
        resize.x_root = event.x_root;
        resize.y_root = event.y_root;
        if (sides.left) resize.w -= dx else if (sides.right) resize.w += dx;
        if (sides.up) resize.h -= dy else if (sides.down) resize.h += dy;

        const size = drag.constrain(resize.window, resize.w, resize.h, resize.bars);
        const before = resize.before;
        resize.rect.w = size.w;
        resize.rect.h = size.h;
        // The opposite edge stays where it is
        if (sides.left) resize.rect.x = before.x + before.w - size.w;
        if (sides.up) resize.rect.y = before.y + before.h - size.h;
    }

    fn finish(resize: *Resize) void {
        resize.showSize();
        resize.toggle();
        input.wUngrabKeyboard();
        geometryview.WUnmapGeometryView(geometryview.of(resize.screen));
        input.wUngrabServer();
        drag.forgetMaximized(resize.window, resize.rect.w != resize.before.w, resize.rect.h != resize.before.h);
        resize.configure();
        x11_client.wWindowSynthConfigureNotify(resize.window);
    }
};
