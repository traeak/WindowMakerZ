//! Selecting several windows, to do something with all of them.

const common = @import("common.zig");
const cores = @import("x11/window.zig");
const cursors = @import("x11/cursors.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const icons = @import("icon.zig");
const input = @import("x11/input.zig");
const outline = @import("x11/outline.zig");
const screens = @import("screen.zig");
const windowlist = @import("windowlist.zig");
const windows = @import("window.zig");
const c = common.c;

pub fn unselectAll(screen: *screens.Screen) void {
    while (true) {
        // Each one leaves the list
        const left = windowlist.windows(screen.selected_windows);
        if (left.len == 0) break;
        const window = left[0];
        if (window.flags.miniaturized) if (@as(?*icons.Icon, window.icon)) |icon| if (icon.selected) icons.wIconSelect(icon);
        focus.wSelectWindow(window, c.False);
    }
    windowlist.free(&screen.selected_windows);
}

/// The user draws a frame around them, beginning with this click.
pub fn drawFrame(screen: *screens.Screen, press: *const events.Event) void {
    if (input.wGrabPointer(screen.root_win, c.False, input.drag_events, cursors.shapes.normal) == 0) return;
    input.wGrabServer();
    unselectAll(screen);

    var frame: Frame = .{ .x1 = press.x_root, .y1 = press.y_root, .x2 = press.x_root, .y2 = press.y_root };
    frame.toggle(screen);
    var event: events.Event = undefined;
    while (true) {
        events.wWaitForEvent(c.ButtonReleaseMask | c.PointerMotionMask | c.ButtonPressMask, &event);
        switch (event.type) {
            c.MotionNotify => {
                frame.toggle(screen);
                frame = .{
                    .x1 = @min(press.x_root, event.x_root),
                    .y1 = @min(press.y_root, event.y_root),
                    .x2 = @max(press.x_root, event.x_root),
                    .y2 = @max(press.y_root, event.y_root),
                };
                frame.toggle(screen);
            },
            c.ButtonPress => {},
            c.ButtonRelease => if (event.button == press.button) break,
            else => events.wHandleEvent(&event),
        }
    }
    frame.toggle(screen);
    input.wUngrabServer();
    input.wUngrabPointer();
    frame.select(screen);
}

const Frame = struct {
    x1: c_int,
    y1: c_int,
    x2: c_int,
    y2: c_int,

    /// Drawing it again removes it.
    fn toggle(frame: Frame, screen: *const screens.Screen) void {
        outline.wToggleRectangle(screen, frame.x1, frame.y1, frame.x2 - frame.x1, frame.y2 - frame.y1);
    }

    /// Those that are completely inside.
    fn select(frame: Frame, screen: *const screens.Screen) void {
        var next: ?*windows.Window = screen.focused_window;
        while (next) |window| : (next = window.prev) {
            if (window.flags.miniaturized or window.flags.hidden) continue;
            if (window.frame.*.workspace != screen.current_workspace and !common.isOmnipresent(window)) continue;
            const core: *const cores.Core = window.frame.*.core;
            if (window.frame_x >= frame.x1 and window.frame_y >= frame.y1 and
                window.frame_x +| core.width <= frame.x2 and window.frame_y +| core.height <= frame.y2)
            {
                focus.wSelectWindow(window, c.True);
            }
        }
    }
};
