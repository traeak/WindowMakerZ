//! What the user sees while a window is moved or resized: its outline, and its position
//! or its size.

const common = @import("common.zig");
const directions = @import("directions.zig");
const windowlist = @import("windowlist.zig");
const c = common.c;
const heads = @import("heads.zig");
const framewin = @import("framewin.zig");
const freespace = @import("freespace.zig");
const geometryview = @import("geometryview.zig");
const keyboard = @import("x11/keyboard.zig");
const outline = @import("x11/outline.zig");
const xinerama = @import("xinerama.zig");
const arrange = @import("arrange.zig");
const cores = @import("x11/window.zig");
const events = @import("x11/events.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const Point = freespace.Point;
const Rect = freespace.Rect;

/// Programs can put their windows anywhere, also where our numbers end.
pub fn int(number: i64) c_int {
    return @truncate(number);
}

/// A window without a border has one while it is selected.
pub fn borderOf(window: *const windows.Window) i64 {
    return if (window.flags.selected or common.hasBorder(window)) window.screen_ptr.*.frame_border_width else 0;
}

/// Without the border.
pub fn rectOf(window: *const windows.Window) Rect {
    const core: *const cores.Core = window.frame.?.core;
    return .{ .x = window.frame_x, .y = window.frame_y, .w = core.width, .h = core.height };
}

/// Where it is after such a move. A part of it stays on the screen.
fn moved(window: *const windows.Window, dx: i64, dy: i64) Rect {
    const screen: *const screens.Screen = window.screen_ptr;
    var rect = rectOf(window);
    rect.x = reachable(rect.x + dx, rect.w, screen.scr_width);
    rect.y = reachable(rect.y + dy, rect.h, screen.scr_height);
    return rect;
}

fn reachable(place: i64, size: i64, end: i64) i64 {
    const least = 20;
    return if (place + size < least) least - size else @min(place, end - least);
}

/// Moves all selected windows, or this one if there are none.
pub fn moveWindows(window: *windows.Window, dx: i64, dy: i64) void {
    const selected = windowlist.windows(window.screen_ptr.*.selected_windows);
    if (selected.len == 0) {
        return windowplace.wWindowMove(window, int(window.frame_x + dx), int(window.frame_y + dy));
    }
    for (selected) |one| {
        const rect = moved(one, dx, dy);
        windowplace.wWindowMove(one, int(rect.x), int(rect.y));
    }
}

/// The size of the frame that the program allows. `bars` is what is not for the program.
pub fn constrain(window: *windows.Window, width: i64, height: i64, bars: i64) freespace.Size {
    var w: c_uint = @bitCast(int(width));
    var h: c_uint = @bitCast(int(height - bars));
    windowplace.wWindowConstrainSize(window, &w, &h);
    return .{ .w = @as(c_int, @bitCast(w)), .h = @as(c_int, @bitCast(h)) + bars };
}

/// After the user has chosen another width or height.
pub fn forgetMaximized(window: *windows.Window, width: bool, height: bool) void {
    const both = directions.maximus | directions.central;
    var gone: u16 = 0;
    if (width) gone |= directions.horizontal | directions.top | directions.bottom | both;
    if (height) gone |= directions.vertical | directions.left | directions.right | both;
    window.flags.maximized &= ~gone;
}

// The outline. Drawing it again removes it.

/// The size is without the border.
pub fn toggleOutline(window: *const windows.Window, rect: Rect) void {
    const screen: *const screens.Screen = window.screen_ptr;
    const border = borderOf(window);
    const w = rect.w + 2 * border;
    outline.wToggleRectangle(screen, int(rect.x), int(rect.y), int(w - 1), int(rect.h + 2 * border - 1));
    if (window.flags.shaded) return;

    // There may be no frame yet
    const title = if (common.hasTitlebar(window)) framewin.newTitleHeight(screen) else 0;
    const top = rect.y + border;
    if (title > 0) toggleLine(screen, rect.x, w, top + title - 1);
    if (common.hasResizebar(window)) toggleLine(screen, rect.x, w, top + rect.h - c.RESIZEBAR_HEIGHT);
}

fn toggleLine(screen: *const screens.Screen, x: i64, w: i64, y: i64) void {
    outline.wToggleLine(screen, int(x), int(y), int(x + w), int(y));
}

/// Those of all windows that moveWindows() would move.
pub fn toggleOutlines(window: *const windows.Window, dx: i64, dy: i64) void {
    const selected = window.screen_ptr.*.selected_windows;
    if (selected == null) {
        var rect = rectOf(window);
        rect.x += dx;
        rect.y += dy;
        return toggleOutline(window, rect);
    }
    for (windowlist.windows(selected)) |one| toggleOutline(one, moved(one, dx, dy));
}

// Position and size

/// Around this point, but not outside of the monitor.
pub fn centerDisplay(screen: *screens.Screen, x: i64, y: i64) void {
    var w: c_uint = undefined;
    var h: c_uint = undefined;
    geometryview.WGetGeometryViewSize(geometryview.of(screen), &w, &h);
    const place: Point = .{ .x = x - w / 2, .y = y - h / 2 };

    var area: Rect = .{ .x = 0, .y = 0, .w = screen.scr_width, .h = screen.scr_height };
    if (screen.xine_info.count != 0) {
        var flags: c_int = undefined;
        const head = xinerama.wGetRectPlacementInfo(screen, .{
            .pos = .{ .x = int(place.x), .y = int(place.y) },
            .size = .{ .width = w, .height = h },
        }, &flags);
        if (flags & (xinerama.is_dead | xinerama.is_partial) != 0) area = heads.rectOf(xinerama.wGetRectForHead(screen, head));
    }
    geometryview.WMoveGeometryView(geometryview.of(screen), int(inside(place.x, w, area.x, area.x + area.w)), int(inside(place.y, h, area.y, area.y + area.h)));
}

fn inside(place: i64, size: i64, start: i64, end: i64) i64 {
    if (place <= start) return start + 1;
    return if (size <= end) @min(place, end - size) else place;
}

/// `kind` is one of WDIS_...
fn placeDisplay(window: *windows.Window, kind: c_int, rect: Rect) void {
    const screen: *screens.Screen = window.screen_ptr;
    switch (kind) {
        preferences.geometry.center => {
            const head = headOf(window);
            centerDisplay(screen, head.x + @divTrunc(head.w, 2), head.y + @divTrunc(head.h, 2));
        },
        preferences.geometry.corner => {
            const head = headOf(window);
            centerDisplay(screen, head.x + 1, head.y + 1);
        },
        preferences.geometry.floating => centerDisplay(screen, rect.x + @divTrunc(rect.w, 2), rect.y + @divTrunc(rect.h, 2)),
        else => {},
    }
}

fn headOf(window: *windows.Window) Rect {
    return heads.rectOf(xinerama.wGetRectForHead(window.screen_ptr, xinerama.wGetHeadForWindow(window)));
}

fn next(kind: i8) i8 {
    return if (kind == preferences.geometry.none) preferences.geometry.line else kind + 1;
}

pub fn startPosition(window: *windows.Window, rect: Rect) void {
    const screen: *screens.Screen = window.screen_ptr;
    const kind = preferences.move_display;
    if (kind == preferences.geometry.line or kind == preferences.geometry.none) return;
    placeDisplay(window, kind, rect);
    geometryview.WMapGeometryView(geometryview.of(screen));
    geometryview.WSetGeometryViewShownPosition(geometryview.of(screen), int(rect.x), int(rect.y));
}

pub fn showPosition(window: *const windows.Window, x: i64, y: i64) void {
    if (preferences.move_display != preferences.geometry.line) geometryview.WSetGeometryViewShownPosition(geometryview.of(window.screen_ptr), int(x), int(y));
}

/// The next kind. There is no position on the outline.
pub fn cyclePosition(window: *windows.Window, rect: Rect) void {
    const screen: *screens.Screen = window.screen_ptr;
    const kind = &preferences.move_display;
    kind.* = next(kind.*);
    if (kind.* == preferences.geometry.line) kind.* = next(kind.*);
    if (kind.* == preferences.geometry.none) return geometryview.WUnmapGeometryView(geometryview.of(screen));
    placeDisplay(window, kind.*, rect);
    geometryview.WMapGeometryView(geometryview.of(screen));
}

pub fn startSize(window: *windows.Window, rect: Rect) void {
    const kind = preferences.size_display;
    if (kind == preferences.geometry.line or kind == preferences.geometry.none) return;
    placeDisplay(window, kind, rect);
    geometryview.WMapGeometryView(geometryview.of(window.screen_ptr));
    showSize(window, rect, false);
}

/// In the units of the program. If it is shown on the outline, this also removes it.
pub fn showSize(window: *const windows.Window, rect: Rect, at_right: bool) void {
    const screen: *const screens.Screen = window.screen_ptr;
    const frame: *const framewin.Frame = window.frame.?;
    const hints: *const c.XSizeHints = window.normal_hints;
    const height = rect.h - frame.top_width - frame.bottom_width;
    const columns = int(@divTrunc(rect.w - hints.base_width, hints.width_inc));
    const rows = int(@divTrunc(height - hints.base_height, hints.height_inc));
    if (preferences.size_display != preferences.geometry.line) {
        return geometryview.WSetGeometryViewShownSize(geometryview.of(screen), @bitCast(columns), @bitCast(rows));
    }
    const border = borderOf(window);
    const left = rect.x + border - 1;
    const top = rect.y + border;
    const inner = top + frame.top_width;
    outline.wToggleMeasures(
        screen,
        int(left),
        int(left + rect.w),
        int(top),
        int(top + rect.h),
        int(inner),
        int(inner + height),
        @intFromBool(at_right),
        columns,
        rows,
    );
}

pub fn cycleSize(window: *windows.Window, rect: Rect, at_right: bool) void {
    const screen: *screens.Screen = window.screen_ptr;
    const kind = &preferences.size_display;
    kind.* = next(kind.*);
    if (kind.* == preferences.geometry.line or kind.* == preferences.geometry.none) return geometryview.WUnmapGeometryView(geometryview.of(screen));
    placeDisplay(window, kind.*, rect);
    geometryview.WMapGeometryView(geometryview.of(screen));
    showSize(window, rect, at_right);
}

// For the loops that follow the pointer

var last_motion: c.Time = 0;

/// Some mice tell more than we can show.
pub fn isTooSoon(event: *const events.Event) bool {
    if (event.type != c.MotionNotify) return false;
    if (event.time -% last_motion < c.DELAY_BETWEEN_MOUSE_SAMPLING) return true;
    last_motion = event.time;
    return false;
}

/// Shift changes how the position and the size are shown.
pub fn isShift(event: *const events.Event) bool {
    return event.keycode == keyboard.wKeycodeOf(c.XK_Shift_L) or event.keycode == keyboard.wKeycodeOf(c.XK_Shift_R);
}

/// The monitor where the window is, if icons have to follow it to another one.
pub fn monitorOf(window: *windows.Window) ?c_int {
    if (preferences.auto_arrange_icons == 0 or window.screen_ptr.*.xine_info.count <= 1) return null;
    return xinerama.wGetHeadForWindow(window);
}

pub fn arrangeIfMoved(window: *windows.Window, before: ?c_int) void {
    const monitor = before orelse return;
    if (monitor != xinerama.wGetHeadForWindow(window)) arrange.wArrangeIcons(window.screen_ptr, c.True);
}
