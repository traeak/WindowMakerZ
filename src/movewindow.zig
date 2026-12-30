//! Moving windows with the mouse.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const cursors = @import("x11/cursors.zig");
const directions_zig = @import("directions.zig");
const c = common.c;
const gpa = common.gpa;
const drag = @import("dragdisplay.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const freespace = @import("freespace.zig");
const geometryview = @import("geometryview.zig");
const heads = @import("heads.zig");
const input = @import("x11/input.zig");
const maximize = @import("maximize.zig");
const preferences = @import("preferences.zig");
const present = @import("x11/present.zig");
const screens = @import("screen.zig");
const Other = @import("resistance.zig").Other;
const Others = @import("resistance.zig").Others;
const selectwindows = @import("selectwindows.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const x11_client = @import("x11/client.zig");
const xinerama = @import("xinerama.zig");
const Point = freespace.Point;
const Rect = freespace.Rect;

/// Together with the other selected windows if it is one of them. Returns whether it was
/// moved. It may be gone then.
pub fn wMouseMoveWindow(window: *windows.Window, press: *const events.Event) c.Bool {
    if (!common.isMovable(window)) return c.False;
    const screen: *screens.Screen = window.screen_ptr;
    const monitor = drag.monitorOf(window);
    if (needsSaveUnder()) cores.wCoreSaveUnder(window.frame.*.core, c.True);
    if (!window.flags.selected) selectwindows.unselectAll(screen);

    var move: Move = .init(window, press);
    defer move.others.deinit(gpa);
    if (move.run() == .gone) return c.True;

    if (needsSaveUnder()) cores.wCoreSaveUnder(window.frame.*.core, c.False);
    if (!move.started) return c.False;
    drag.arrangeIfMoved(window, monitor);
    maximize.update_saved_geometry(window);
    return c.True;
}

fn needsSaveUnder() bool {
    return preferences.opaque_move != 0 and preferences.use_saveunders == 0;
}

const Move = struct {
    window: *windows.Window,
    screen: *screens.Screen,
    press: *const events.Event,
    /// This must not change in between.
    is_opaque: bool,
    started: bool = false,
    /// The pointer was taken to the other side of the screen.
    warped: bool = false,

    others: Others,
    /// Where the window or its outline is, with the border.
    rect: Rect,
    /// Where it would be without resistance.
    wanted: Point,
    pointer: Point,
    old_pointer: Point,
    /// How often the user has rubbed the window against the edge of the screen. Negative
    /// after a move upwards.
    rubs: i32 = 0,
    snap: Snap = .none,

    fn init(window: *windows.Window, press: *const events.Event) Move {
        const border = drag.borderOf(window);
        var rect = drag.rectOf(window);
        rect.w += 2 * border;
        rect.h += 2 * border;
        const pointer: Point = .{ .x = press.x_root, .y = press.y_root };
        return .{
            .window = window,
            .screen = window.screen_ptr,
            .press = press,
            .is_opaque = preferences.opaque_move != 0,
            .others = othersOf(window),
            .rect = rect,
            .wanted = .{ .x = rect.x, .y = rect.y },
            .pointer = pointer,
            .old_pointer = pointer,
        };
    }

    fn run(move: *Move) enum { done, gone } {
        const window = move.window;
        var event: events.Event = undefined;
        while (true) {
            if (move.warped) {
                // That causes no event, so the last one has to do
                _ = input.wQueryPointer(move.screen, null, &event.x_root, &event.y_root, null);
            } else {
                events.wWaitForEvent(c.KeyPressMask | c.ButtonMotionMask | c.PointerMotionHintMask |
                    c.ButtonReleaseMask | c.ButtonPressMask | c.ExposureMask, &event);
                if (event.type == c.MotionNotify) {
                    while (events.wTakeEventOf(c.ButtonMotionMask, c.None, &event) != 0) {}
                    if (drag.isTooSoon(&event)) continue;
                }
            }
            switch (event.type) {
                c.KeyPress => if (drag.isShift(&event) and move.started and move.isAlone()) move.cycleDisplay(),
                c.MotionNotify => {
                    move.updateSnap();
                    if (move.started) {
                        if (!move.follow(&event)) return .gone;
                    } else if (@abs(move.press.x_root -% event.x_root) >= c.MOVE_THRESHOLD or
                        @abs(move.press.y_root -% event.y_root) >= c.MOVE_THRESHOLD)
                    {
                        move.start();
                    }
                },
                c.ButtonPress => {},
                c.ButtonRelease => {
                    if (window.moveresize.active == 0 and event.button != move.press.button) continue;
                    if (move.started) move.finish(&event);
                    if (window.moveresize.active != 0) {
                        input.wUngrabPointer();
                        window.moveresize.active = 0;
                    }
                    return .done;
                },
                else => if (move.started and !move.is_opaque) {
                    move.toggle();
                    input.wUngrabServer();
                    events.wHandleEvent(&event);
                    events.wWaitForServer();
                    input.wGrabServer();
                    move.toggle();
                } else {
                    events.wHandleEvent(&event);
                },
            }
        }
    }

    /// No other windows come along.
    fn isAlone(move: *const Move) bool {
        return move.screen.selected_windows == null;
    }

    fn hasNoDisplay(move: *const Move) bool {
        return preferences.move_display == preferences.geometry.line and move.isAlone();
    }

    /// Draws or removes the outline.
    fn toggle(move: *const Move) void {
        if (move.is_opaque) return;
        drag.toggleOutlines(move.window, move.rect.x - move.window.frame_x, move.rect.y - move.window.frame_y);
    }

    fn cycleDisplay(move: *Move) void {
        move.toggle();
        if (hasNoDisplay(move)) input.wUngrabServer();
        drag.cyclePosition(move.window, move.rect);
        if (hasNoDisplay(move)) input.wGrabServer();
        move.toggle();
    }

    fn start(move: *Move) void {
        const window = move.window;
        if (window.flags.maximized != 0) switch (preferences.drag_maximized_window) {
            preferences.maximized_drag.restore => move.restoreSize(),
            preferences.maximized_drag.unmaximize => {
                window.flags.maximized = 0;
                window.flags.old_maximized = 0;
            },
            else => {},
        };
        input.wChangeGrabCursor(cursors.shapes.move);
        move.started = true;
        input.wGrabKeyboard(move.screen.root_win, c.False);
        if (move.isAlone()) drag.startPosition(window, move.rect);
        move.toggle();
        if (!move.is_opaque or move.hasNoDisplay()) input.wGrabServer();
    }

    /// The pointer stays above the same part of the title bar.
    fn restoreSize(move: *Move) void {
        const window = move.window;
        const core = window.frame.*.core;
        const x: f32 = @floatFromInt(move.pointer.x);
        const part = @as(f32, @floatFromInt(move.pointer.x - window.frame_x)) / @as(f32, @floatFromInt(core.*.width));
        const y = window.frame_y;
        maximize.wUnmaximizeWindow(window);
        const left = @mulAdd(f32, -part, @floatFromInt(core.*.width), x);
        windowplace.wWindowMove(window, std.math.lossyCast(c_int, left), y);
        move.rect.x = window.frame_x;
        move.rect.y = window.frame_y;
        move.wanted = .{ .x = window.frame_x, .y = window.frame_y };
    }

    /// Returns false if the window is gone.
    fn follow(move: *Move, event: *const events.Event) bool {
        move.toggleSnap();
        move.moveTo(.{ .x = event.x_root, .y = event.y_root });
        move.toggleSnap();
        if (move.warped or preferences.no_autowrap != 0) {
            move.warped = false;
            return true;
        }

        if (move.hasNoDisplay()) input.wUngrabServer();
        move.toggle();
        if (move.changeWorkspace()) {
            if (windows.wWindowIsThere(move.screen, move.window) == 0) {
                move.giveUp();
                return false;
            }
            // There are other windows now
            if (move.hasResistance()) {
                move.others.deinit(gpa);
                move.others = othersOf(move.window);
            }
            move.warped = true;
        }
        move.toggle();
        if (move.hasNoDisplay()) {
            events.wWaitForServer();
            input.wGrabServer();
        }
        return true;
    }

    fn giveUp(move: *Move) void {
        // Its outline cannot be removed without the window
        if (move.snap != .none) present.wRepaintScreen(move.screen);
        geometryview.WUnmapGeometryView(geometryview.of(move.screen));
        input.wUngrabKeyboard();
        input.wUngrabPointer();
        input.wUngrabServer();
    }

    fn hasResistance(move: *const Move) bool {
        return move.isAlone() and preferences.edge_resistance > 0;
    }

    fn moveTo(move: *Move, pointer: Point) void {
        const window = move.window;
        const dx = pointer.x - move.pointer.x;
        const dy = pointer.y - move.pointer.y;
        move.old_pointer = move.pointer;
        move.pointer = pointer;
        move.wanted.x += dx;
        move.wanted.y += dy;

        const rect = move.rect;
        var x = if (dx > 0) @max(rect.x, move.wanted.x) else if (dx < 0) @min(rect.x, move.wanted.x) else rect.x;
        var y = if (dy > 0) @max(rect.y, move.wanted.y) else if (dy < 0) @min(rect.y, move.wanted.y) else rect.y;
        const resists = move.hasResistance();
        if (resists and (dx != 0 or dy != 0)) {
            const head = xinerama.wGetHeadForPointerLocation(move.screen);
            const monitor = heads.rectOf(xinerama.wGetRectForHead(move.screen, head));
            const usable = xinerama.UsableAreas.of(move.screen).?.windows[@intCast(head)];
            const how: @import("resistance.zig").Settings = .{
                .distance = @divTrunc(@as(i64, preferences.edge_resistance) * 20, 30),
                .attract = preferences.attract != 0,
            };
            const area: @import("resistance.zig").Area = .{
                .x1 = @max(usable.x1, monitor.x),
                .y1 = @max(usable.y1, monitor.y),
                .x2 = @min(usable.x2, monitor.x + monitor.w),
                .y2 = @min(usable.y2, monitor.y + monitor.h),
            };
            if (move.others.stopX(rect, dx, move.wanted.x, area, how)) |stop| x = stop;
            if (move.others.stopY(rect, dy, move.wanted.y, area, how)) |stop| y = stop;
        }
        if (x == rect.x and y == rect.y) return;

        move.toggle();
        move.rect.x = x;
        move.rect.y = y;
        if (move.is_opaque) drag.moveWindows(window, x - window.frame_x, y - window.frame_y);
        if (move.isAlone() and preferences.move_display == preferences.geometry.floating) {
            drag.centerDisplay(move.screen, x + @divTrunc(rect.w, 2), y + @divTrunc(rect.h, 2));
        }
        move.toggle();
        if (move.isAlone()) drag.showPosition(window, x, y);
        if (resists) move.others.update(rect, x, y);
    }

    fn finish(move: *Move, release: *const events.Event) void {
        const window = move.window;
        const screen = move.screen;
        if (move.snap != .none) {
            move.toggle();
            move.toggleSnap();
            maximize.handleMaximize(window, move.snap.directions());
            move.snap = .none;
        } else if (!move.is_opaque) {
            move.toggle();
            events.wWaitForServer();
            drag.moveWindows(window, move.rect.x - window.frame_x, move.rect.y - window.frame_y);
        }
        if (!@hasDecl(c, "CONFIGURE_WINDOW_WHILE_MOVING")) x11_client.wWindowSynthConfigureNotify(window);
        input.wUngrabKeyboard();
        input.wUngrabServer();
        if (!move.is_opaque) {
            windowplace.wWindowChangeWorkspace(window, screen.current_workspace);
            focus.wSetFocusTo(screen, window);
        }
        // They would change the focus
        discardUntil(release.time, c.EnterNotify);
        discardUntil(release.time, c.LeaveNotify);
        if (move.isAlone()) geometryview.WUnmapGeometryView(geometryview.of(screen));
    }

    // To another workspace

    /// If the pointer is at the edge of the screen. Returns whether it has happened.
    fn changeWorkspace(move: *Move) bool {
        const screen = move.screen;
        const current = screen.current_workspace;
        const last = screen.workspace_count - 1;
        const cycles = preferences.ws_cycle != 0;
        if (move.pointer.x <= 1) {
            if (current > 0) return move.cross(current - 1, .left);
            if (current == 0 and cycles) return move.cross(last, .left);
        } else if (move.pointer.x < screen.scr_width - 2) {
            move.rubs = 0;
        } else if (current < last) {
            return move.cross(current + 1, .right);
        } else if (current == last) {
            if (cycles or screen.workspace_count == c.MAX_WORKSPACES) return move.cross(0, .right);
            // Whoever insists gets a new one
            if (move.old_pointer.x == move.pointer.x and preferences.ws_advance != 0) move.countRubs();
            if (@abs(move.rubs) > 2) {
                _ = workspaces.wWorkspaceNew(screen);
                return move.cross(screen.current_workspace + 1, .right);
            }
        }
        return false;
    }

    fn countRubs(move: *Move) void {
        const down = move.pointer.y - move.old_pointer.y;
        if (move.rubs > 0 and -down > c.MOVE_THRESHOLD) {
            move.rubs = -(move.rubs + 1);
        } else if (move.rubs <= 0 and down > c.MOVE_THRESHOLD) {
            move.rubs = -move.rubs + 1;
        }
    }

    /// The window may be gone afterwards.
    fn cross(move: *Move, workspace: c_int, to: enum { left, right }) bool {
        const window = move.window;
        const screen = move.screen;
        move.rubs = 0;
        if (move.is_opaque) {
            // It should not disappear in between
            window.flags.changing_workspace = true;
            windowplace.wWindowChangeWorkspace(window, workspace);
        }
        workspaces.wWorkspaceChange(screen, workspace);
        if (windows.wWindowIsThere(screen, window) == 0) return true;
        window.flags.changing_workspace = false;

        const distance = screen.scr_width - 20;
        input.wWarpPointerBy(if (to == .left) distance else -distance, 0);
        events.wWaitForServer();
        var event: events.Event = undefined;
        while (events.wTakeEventOf(c.ButtonMotionMask, c.None, &event) != 0) {}
        if (!move.is_opaque) {
            _ = input.wGrabPointer(screen.root_win, c.True, c.PointerMotionMask | c.ButtonReleaseMask | c.ButtonPressMask, cursors.shapes.move);
        }
        return true;
    }

    // Snapping

    fn updateSnap(move: *Move) void {
        if (!common.isResizable(move.window) or preferences.window_snapping == 0) return;
        var snap: Snap = .at(move.screen, move.pointer);
        // The other edges lead to another workspace
        if (preferences.no_autowrap == 0 and snap != .top and snap != .bottom) snap = .none;
        if (move.snap == snap) return;
        move.toggleSnap();
        move.snap = snap;
        move.toggleSnap();
    }

    /// Shows where the window will be when the user lets it go.
    fn toggleSnap(move: *const Move) void {
        if (move.snap == .none) return;
        const window = move.window;
        const head = xinerama.wGetHeadForWindow(window);
        const border = 2 * drag.borderOf(window);
        var rect = move.snap.partOf(heads.rectOf(xinerama.wGetRectForHead(move.screen, head)));
        rect.w -= border;
        rect.h -= border;
        drag.toggleOutline(window, rect);
    }
};

/// Those that can stop this window.
fn othersOf(window: *const windows.Window) Others {
    const screen: *const screens.Screen = window.screen_ptr;
    var list: std.ArrayList(Other) = .empty;
    defer list.deinit(gpa);
    var next: ?*const windows.Window = screen.focused_window;
    while (next) |one| : (next = one.prev) {
        const flags = one.flags;
        if (one == window or one.frame.*.workspace != screen.current_workspace) continue;
        if (flags.miniaturized or flags.hidden or flags.obscured or common.hasAttribute(one, "sunken")) continue;
        list.append(gpa, edgesOf(one)) catch common.oom();
    }
    return Others.init(gpa, list.items, edgesOf(window)) catch common.oom();
}

fn edgesOf(window: *const windows.Window) Other {
    const rect = drag.rectOf(window);
    const border = 2 * drag.borderOf(window);
    return .{ .left = rect.x, .top = rect.y, .right = rect.x + rect.w + border - 1, .bottom = rect.y + rect.h + border - 1 };
}

fn discardUntil(time: c.Time, kind: c_int) void {
    var event: events.Event = undefined;
    while (events.wTakeEvent(kind, c.None, &event) != 0) {
        if (event.time > time) return events.wPutBackEvent(&event);
    }
}

/// A window that is let go at the edge of the screen fills a part of it.
const Snap = enum {
    none,
    left,
    right,
    top,
    bottom,
    top_left,
    top_right,
    bottom_left,
    bottom_right,

    fn at(screen: *const screens.Screen, point: Point) Snap {
        const edge = preferences.snap_edge_detect;
        const corner = preferences.snap_corner_detect;
        const right: i64 = screen.scr_width;
        const bottom: i64 = screen.scr_height;
        const in_top = point.y < corner;
        const in_bottom = point.y >= bottom - corner;
        if (point.x < corner and in_top) return .top_left;
        if (point.x < corner and in_bottom) return .bottom_left;
        if (point.x < edge) return .left;
        if (point.x >= right - corner and in_top) return .top_right;
        if (point.x >= right - corner and in_bottom) return .bottom_right;
        if (point.x >= right - edge) return .right;
        if (point.y < edge) return .top;
        if (point.y >= bottom - edge) return .bottom;
        return .none;
    }

    fn partOf(snap: Snap, monitor: Rect) Rect {
        var rect = monitor;
        switch (snap) {
            .none, .top, .bottom => {},
            else => rect.w = @divTrunc(rect.w, 2),
        }
        switch (snap) {
            .none, .left, .right => {},
            .top => if (preferences.snap_to_top_maximizes_fullscreen == 0) {
                rect.h = @divTrunc(rect.h, 2);
            },
            else => rect.h = @divTrunc(rect.h, 2),
        }
        switch (snap) {
            .right, .top_right, .bottom_right => rect.x += rect.w,
            else => {},
        }
        switch (snap) {
            .bottom, .bottom_left, .bottom_right => rect.y += rect.h,
            else => {},
        }
        return rect;
    }

    fn directions(snap: Snap) c_int {
        return switch (snap) {
            .none => 0,
            .left => directions_zig.vertical | directions_zig.left,
            .right => directions_zig.vertical | directions_zig.right,
            .top => if (preferences.snap_to_top_maximizes_fullscreen != 0)
                directions_zig.horizontal | directions_zig.vertical
            else
                directions_zig.horizontal | directions_zig.top,
            .bottom => directions_zig.horizontal | directions_zig.bottom,
            .top_left => directions_zig.top | directions_zig.left,
            .top_right => directions_zig.top | directions_zig.right,
            .bottom_left => directions_zig.bottom | directions_zig.left,
            .bottom_right => directions_zig.bottom | directions_zig.right,
        };
    }
};
