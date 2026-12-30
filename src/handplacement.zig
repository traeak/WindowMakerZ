//! The user chooses the place of a new window.

const common = @import("common.zig");
const cursors = @import("x11/cursors.zig");
const c = common.c;
const drag = @import("dragdisplay.zig");
const events = @import("x11/events.zig");
const framewin = @import("framewin.zig");
const freespace = @import("freespace.zig");
const geometryview = @import("geometryview.zig");
const input = @import("x11/input.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windows = @import("window.zig");
const Point = freespace.Point;
const Rect = freespace.Rect;

/// Returns after a click. The window has no frame yet; `client` is the size of what will be
/// inside.
pub fn ask(window: *windows.Window, client: freespace.Size) Point {
    const screen: *screens.Screen = window.screen_ptr;
    if (input.wGrabPointer(screen.root_win, c.True, c.PointerMotionMask | c.ButtonPressMask, cursors.shapes.normal) == 0) return .{ .x = 0, .y = 0 };

    // The pointer is in the middle of the title bar
    const title: i64 = if (common.hasTitlebar(window)) framewin.newTitleHeight(screen) else 0;
    var rect: Rect = .{ .x = 0, .y = 0, .w = client.w, .h = client.h + title };
    if (common.hasResizebar(window)) rect.h += c.RESIZEBAR_HEIGHT;

    input.wGrabKeyboard(screen.root_win, c.False);
    var x: c_int = undefined;
    var y: c_int = undefined;
    _ = input.wQueryPointer(screen, null, &x, &y, null);
    rect.x = x - @divTrunc(rect.w, 2);
    rect.y = y - @divTrunc(title, 2);
    drag.startPosition(window, rect);
    drag.toggleOutline(window, rect);

    var event: events.Event = undefined;
    while (true) {
        events.wWaitForEvent(c.PointerMotionMask | c.ButtonPressMask | c.ExposureMask | c.KeyPressMask, &event);
        if (drag.isTooSoon(&event)) continue;
        switch (event.type) {
            c.KeyPress => if (drag.isShift(&event)) {
                drag.toggleOutline(window, rect);
                drag.cyclePosition(window, rect);
                drag.toggleOutline(window, rect);
            },
            c.MotionNotify => {
                drag.toggleOutline(window, rect);
                rect.x = event.x_root - @divTrunc(rect.w, 2);
                rect.y = event.y_root - @divTrunc(title, 2);
                if (preferences.move_display == preferences.geometry.floating) {
                    drag.centerDisplay(screen, event.x_root, event.y_root + @divTrunc(rect.h - title, 2));
                }
                drag.showPosition(window, rect.x, rect.y);
                drag.toggleOutline(window, rect);
            },
            c.ButtonPress => break,
            else => events.wHandleEvent(&event),
        }
    }
    drag.toggleOutline(window, rect);
    events.wWaitForServer();
    input.wUngrabPointer();
    input.wUngrabKeyboard();
    geometryview.WUnmapGeometryView(geometryview.of(screen));
    return .{ .x = rect.x, .y = rect.y };
}
