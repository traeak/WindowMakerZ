//! Moving and resizing windows with the arrow keys, or with h, j, k and l like in vi. With
//! Control they change the size. Return accepts it.

const common = @import("common.zig");
const cursors = @import("x11/cursors.zig");
const windowlist = @import("windowlist.zig");
const c = common.c;
const drag = @import("dragdisplay.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const framewin = @import("framewin.zig");
const geometryview = @import("geometryview.zig");
const input = @import("x11/input.zig");
const keyboard = @import("x11/keyboard.zig");
const maximize = @import("maximize.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const Rect = @import("freespace.zig").Rect;
const selectwindows = @import("selectwindows.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const x11_client = @import("x11/client.zig");

const slowest = c.KEY_CONTROL_WINDOW_WEIGHT;

const Arrow = enum { left, right, up, down };

/// The window may be gone afterwards.
pub fn run(window: *windows.Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    const monitor = drag.monitorOf(window);
    var change: Change = .init(window);

    events.wWaitForServer();
    common.sleep(10000);
    input.wGrabKeyboard(screen.root_win, c.False);
    if (!window.flags.selected) selectwindows.unselectAll(screen);
    input.wGrabServer();
    _ = input.wGrabPointer(screen.root_win, c.True, c.PointerMotionMask | c.ButtonReleaseMask | c.ButtonPressMask, cursors.shapes.normal);
    change.toggle();
    if (window.flags.shaded and screen.selected_windows == null) drag.startPosition(window, change.rect);

    const end = while (true) {
        switch (change.next()) {
            .goes_on => {},
            .gone => return,
            .cancelled, .accepted => |end| break end,
        }
    };

    change.toggle();
    if (change.resizes) change.showSize();
    geometryview.WUnmapGeometryView(geometryview.of(screen));
    input.wUngrabKeyboard();
    input.wUngrabPointer();
    input.wUngrabServer();
    if (end == .accepted) change.apply();
    drag.arrangeIfMoved(window, monitor);
    maximize.update_saved_geometry(window);
}

const State = enum { goes_on, cancelled, accepted, gone };

const Change = struct {
    window: *windows.Window,
    screen: *screens.Screen,
    is_opaque: bool,
    can_move: bool,
    can_resize: bool,
    /// Or else it moves.
    resizes: bool,

    before: Rect,
    /// The height of the title bar and the resize bar.
    bars: i64,
    /// As the program allows it.
    rect: Rect,
    /// The size that the user has asked for.
    w: i64,
    h: i64,
    /// The last one that has changed the size.
    arrow: ?Arrow = null,

    /// In pixels for each key. Grows while a key is held.
    speed: i64 = slowest,
    time: c.Time = 0,

    fn init(window: *windows.Window) Change {
        const rect = drag.rectOf(window);
        const frame: *const framewin.Frame = window.frame.?;
        const can_move = common.isMovable(window);
        const can_resize = common.isResizable(window);
        return .{
            .window = window,
            .screen = window.screen_ptr,
            .is_opaque = preferences.opaque_move_resize_keyboard != 0,
            .can_move = can_move,
            .can_resize = can_resize,
            .resizes = can_resize and !can_move,
            .before = rect,
            .bars = @as(i64, frame.top_width) + frame.bottom_width,
            .rect = rect,
            .w = rect.w,
            .h = rect.h,
        };
    }

    fn isAlone(change: *const Change) bool {
        return change.screen.selected_windows == null;
    }

    /// Draws or removes the outline.
    fn toggle(change: *const Change) void {
        if (change.is_opaque) return;
        const rect = change.rect;
        if (!change.isAlone()) {
            drag.toggleOutlines(change.window, rect.x - change.before.x, rect.y - change.before.y);
        } else if (change.window.flags.shaded) {
            drag.toggleOutline(change.window, .{ .x = rect.x, .y = rect.y, .w = change.w, .h = change.h });
        } else {
            drag.toggleOutline(change.window, rect);
        }
    }

    fn showSize(change: *const Change) void {
        drag.showSize(change.window, change.rect, false);
    }

    /// Waits for the user.
    fn next(change: *Change) State {
        const window = change.window;
        const screen = change.screen;
        var event: events.Event = undefined;
        while (true) {
            events.wWaitForEvent(c.KeyPressMask | c.ButtonReleaseMask | c.ButtonPressMask | c.ExposureMask, &event);
            if (event.type != c.Expose) break;
            events.wHandleEvent(&event);
        }
        change.toggle();
        if (change.resizes) change.showSize();
        input.wUngrabServer();
        events.wWaitForServer();

        var state: State = .goes_on;
        switch (event.type) {
            c.KeyPress => state = change.keyPressed(&event),
            c.ButtonPress, c.ButtonRelease => state = .cancelled,
            else => events.wHandleEvent(&event),
        }
        if (state == .gone) {
            geometryview.WUnmapGeometryView(geometryview.of(screen));
            input.wUngrabKeyboard();
            input.wUngrabPointer();
            return .gone;
        }

        input.wGrabServer();
        const rect = change.rect;
        if (window.flags.shaded and change.isAlone()) {
            drag.centerDisplay(screen, rect.x + @divTrunc(change.w, 2), rect.y + @divTrunc(change.h, 2));
        } else if (change.resizes) {
            geometryview.WUnmapGeometryView(geometryview.of(screen));
            drag.startSize(window, rect);
        } else if (change.isAlone()) {
            geometryview.WUnmapGeometryView(geometryview.of(screen));
            drag.startPosition(window, rect);
        }
        change.toggle();
        if (change.resizes) change.showSize() else if (change.isAlone()) drag.showPosition(window, rect.x, rect.y);
        if (change.is_opaque) {
            input.wUngrabServer();
            change.configure();
        }
        return state;
    }

    fn configure(change: *const Change) void {
        const rect = change.rect;
        windowplace.wWindowConfigure(change.window, drag.int(rect.x), drag.int(rect.y), drag.int(rect.w), drag.int(rect.h - change.bars));
    }

    fn keyPressed(change: *Change, event: *events.Event) State {
        change.accelerate(event.time);
        if (change.can_move and change.can_resize) {
            change.resizes = event.state & c.ControlMask != 0 and !change.window.flags.shaded;
            if (change.resizes) selectwindows.unselectAll(change.screen);
        }
        if (drag.isShift(event)) {
            if (change.resizes) {
                drag.cycleSize(change.window, change.rect, false);
            } else {
                drag.cyclePosition(change.window, change.rect);
            }
            return .goes_on;
        }

        var state: State = .goes_on;
        switch (keyboard.wKeysymOfEvent(event)) {
            c.XK_Return, c.XK_KP_Enter => state = .accepted,
            c.XK_Escape => state = .cancelled,
            c.XK_Up, c.XK_KP_Up, c.XK_k => change.go(.up),
            c.XK_Down, c.XK_KP_Down, c.XK_j => change.go(.down),
            c.XK_Left, c.XK_KP_Left, c.XK_h => change.go(.left),
            c.XK_Right, c.XK_KP_Right, c.XK_l => change.go(.right),
            else => {},
        }
        const size = drag.constrain(change.window, change.w, change.h, change.bars);
        change.rect.w = size.w;
        change.rect.h = size.h;
        return if (change.stayOnScreen()) state else .gone;
    }

    fn accelerate(change: *Change, time: c.Time) void {
        const pause = time -% change.time;
        change.time = time;
        if (pause > 50) {
            const divisor = 1 + pause / 100;
            change.speed = if (divisor > change.speed) 0 else @divTrunc(change.speed, @as(i64, @intCast(divisor)));
        } else if (change.speed < 20) {
            change.speed += 1;
        }
        change.speed = @max(change.speed, slowest);
    }

    fn go(change: *Change, arrow: Arrow) void {
        const speed = change.speed;
        if (!change.resizes) return switch (arrow) {
            .left => change.rect.x -= speed,
            .right => change.rect.x += speed,
            .up => change.rect.y -= speed,
            .down => change.rect.y += speed,
        };
        // Several small steps can be needed until the program allows another size. After
        // another key, it starts with what can be seen
        const is_new = change.arrow != arrow;
        change.arrow = arrow;
        switch (arrow) {
            .left, .right => {
                if (is_new) change.w = change.rect.w;
                if (arrow == .left) change.w = @max(1, change.w - speed) else change.w += speed;
            },
            .up, .down => {
                if (is_new) change.h = change.rect.h;
                if (arrow == .up) change.h = @max(1, change.h - speed) else change.h += speed;
            },
        }
    }

    /// Or goes to the next workspace. Returns false if the window is gone then.
    fn stayOnScreen(change: *Change) bool {
        const least = 20;
        const rect = &change.rect;
        const screen = change.screen;
        const right: i64 = screen.scr_width;
        const bottom: i64 = screen.scr_height;
        const current = screen.current_workspace;
        const last = screen.workspace_count - 1;
        if (rect.x + rect.w < least) {
            if (preferences.ws_cycle != 0) {
                workspaces.wWorkspaceChange(screen, if (current == 0) last else current - 1);
                rect.x += right;
            } else {
                rect.x = least - rect.w;
            }
        } else if (rect.x + least > right) {
            if (preferences.ws_cycle != 0) {
                workspaces.wWorkspaceChange(screen, if (current == last) 0 else current + 1);
                rect.x -= right;
            } else {
                rect.x = right - least;
            }
        }
        if (preferences.ws_cycle != 0 and windows.wWindowIsThere(screen, change.window) == 0) return false;
        if (rect.y + rect.h < least) rect.y = least - rect.h else rect.y = @min(rect.y, bottom - least);
        return true;
    }

    fn apply(change: *Change) void {
        const window = change.window;
        const rect = change.rect;
        if (!change.isAlone()) {
            drag.moveWindows(window, rect.x - change.before.x, rect.y - change.before.y);
            for (windowlist.windows(change.screen.selected_windows)) |one| x11_client.wWindowSynthConfigureNotify(one);
        } else if (window.flags.shaded) {
            windowplace.wWindowMove(window, drag.int(rect.x), drag.int(rect.y));
            x11_client.wWindowSynthConfigureNotify(window);
        } else {
            drag.forgetMaximized(window, rect.w != change.before.w, rect.h != change.before.h);
            change.configure();
            x11_client.wWindowSynthConfigureNotify(window);
        }
        windowplace.wWindowChangeWorkspace(window, change.screen.current_workspace);
        focus.wSetFocusTo(change.screen, window);
    }
};
