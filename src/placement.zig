//! Where new windows and icons go.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const freespace = @import("freespace.zig");
const Area = freespace.Area;
const Point = freespace.Point;
const Rect = freespace.Rect;
const Size = freespace.Size;

/// What two sections of a line have in common.
export fn calcIntersectionLength(p1: c_int, l1: c_int, p2: c_int, l2: c_int) c_int {
    return @intCast(freespace.commonLength(p1, l1, p2, l2));
}

export fn calcIntersectionArea(x1: c_int, y1: c_int, w1: c_int, h1: c_int, x2: c_int, y2: c_int, w2: c_int, h2: c_int) c_int {
    const area = freespace.commonArea(.{ .x = x1, .y = y1, .w = w1, .h = h1 }, .{ .x = x2, .y = y2, .w = w2, .h = h2 });
    return @truncate(area);
}

fn areaOf(screen: *c.WScreen, head: c_int, without_icons: bool) Area {
    const area = c.wGetUsableAreaForHead(screen, head, null, @intFromBool(without_icons));
    return .{ .x1 = area.x1, .y1 = area.y1, .x2 = area.x2, .y2 = area.y2 };
}

// Icons

fn isHere(window: *const c.WWindow, workspace: c_int) bool {
    return window.frame.*.workspace == workspace or window.flags.omnipresent or
        common.hasAttribute(window, "omnipresent") or c.wPreferences.sticky_icons != 0;
}

/// Null if it is not an icon, and has none that the user has moved.
fn iconPosition(object: *const c.WCoreWindow, workspace: c_int) ?Point {
    const parent = object.descriptor.parent;
    switch (object.descriptor.parent_type) {
        c.WCLASS_APPICON => {
            const icon: *const c.WAppIcon = @ptrCast(@alignCast(parent));
            return if (icon.docked) null else .{ .x = icon.x_pos, .y = icon.y_pos };
        },
        c.WCLASS_MINIWINDOW => {
            const icon: *const c.WIcon = @ptrCast(@alignCast(parent));
            const owner: *const c.WWindow = icon.owner;
            return if (isHere(owner, workspace) and icon.mapped) .{ .x = owner.icon_x, .y = owner.icon_y } else null;
        },
        c.WCLASS_WINDOW => {
            const window: *const c.WWindow = @ptrCast(@alignCast(parent));
            return if (window.flags.icon_moved and isHere(window, workspace)) .{ .x = window.icon_x, .y = window.icon_y } else null;
        },
        else => return null,
    }
}

/// The screen consists of slots with the size of an icon. An icon that is between
/// them needs more than one.
fn isTaken(screen: *c.WScreen, area: Area, size: i64, place: Point) bool {
    var iterator: c.WMBagIterator = undefined;
    var item = c.WMBagLast(screen.stacking_list, &iterator);
    while (iterator != null) : (item = c.WMBagPrevious(screen.stacking_list, &iterator)) {
        var next: ?*const c.WCoreWindow = @ptrCast(@alignCast(item));
        while (next) |object| : (next = object.stacking.*.under) {
            const icon = iconPosition(object, screen.current_workspace) orelse continue;
            if (icon.x < area.x1 - size or icon.x > area.x2 or icon.y < area.y1 - size or icon.y > area.y2) continue;
            if (usesSlot(icon.x, place.x, size) and usesSlot(icon.y, place.y, size)) return true;
        }
    }
    return false;
}

fn usesSlot(icon: i64, place: i64, size: i64) bool {
    const slot = @divTrunc(place, size);
    return @divTrunc(icon, size) == slot or @divTrunc(icon + @divTrunc(size, 2), size) == slot;
}

export fn PlaceIcon(screen: *c.WScreen, x: *c_int, y: *c_int, head: c_int) void {
    const size: i64 = c.wPreferences.icon_size;
    var area = areaOf(screen, head, false);
    // Not under the dock
    if (screen.dock) |dock| {
        const offset = size + c.DOCK_EXTRA_SPACE;
        if (dock.*.on_right_side) area.x2 -= offset else area.x1 += offset;
    }
    const place = freeSlot(screen, area, size) orelse Point{ .x = 0, .y = 0 };
    x.* = cast(c_int, place.x);
    y.* = cast(c_int, place.y);
}

/// The first one, from the corner that the user has chosen.
fn freeSlot(screen: *c.WScreen, area: Area, size: i64) ?Point {
    const yard = c.wPreferences.icon_yard;
    const vertical = yard & c.IY_VERT != 0;
    const columns = @divTrunc(area.x2 - area.x1, size);
    const rows = @divTrunc(area.y2 - area.y1, size);
    var line: i64 = 0;
    while (line < if (vertical) columns else rows) : (line += 1) {
        var i: i64 = 0;
        while (i < if (vertical) rows else columns) : (i += 1) {
            const column, const row = if (vertical) .{ line, i } else .{ i, line };
            const place: Point = .{
                .x = if (yard & c.IY_RIGHT != 0) area.x2 - size * (column + 1) else area.x1 + size * column,
                .y = if (yard & c.IY_TOP != 0) area.y1 + size * row else area.y2 - size * (row + 1),
            };
            if (!isTaken(screen, area, size, place)) return place;
        }
    }
    return null;
}

// Windows

/// Together with what the window manager puts around it.
fn withFrame(window: *const c.WWindow, size: Size) Size {
    var all = size;
    if (window.frame) |frame| {
        all.h += @as(i64, frame.*.top_width) + frame.*.bottom_width;
    } else {
        if (common.hasTitlebar(window)) all.h += c.TITLEBAR_HEIGHT;
        if (common.hasResizebar(window)) all.h += c.RESIZEBAR_HEIGHT;
    }
    if (common.hasBorder(window)) {
        const border: i64 = window.screen_ptr.*.frame_border_width;
        all.w += 2 * border;
        all.h += 2 * border;
    }
    return all;
}

/// The windows that can be seen.
const Others = struct {
    all: std.ArrayList(Rect) = .empty,
    /// Without those that stay below the others.
    normal: std.ArrayList(Rect) = .empty,

    fn init(screen: *const c.WScreen) error{OutOfMemory}!Others {
        var others: Others = .{};
        errdefer others.deinit();
        var first: ?*const c.WWindow = screen.focused_window;
        while (first) |window| first = window.prev orelse break;
        var next = first;
        while (next) |window| : (next = window.next) {
            const flags = window.flags;
            const frame: *const c.WFrameWindow = window.frame;
            if (!flags.mapped and !(flags.shaded and frame.workspace == screen.current_workspace and !flags.miniaturized and !flags.hidden)) continue;
            const core: *const c.WCoreWindow = frame.core;
            const rect: Rect = .{ .x = window.frame_x, .y = window.frame_y, .w = core.width, .h = core.height };
            try others.all.append(gpa, rect);
            if (core.stacking.*.window_level >= c.WMNormalLevel) try others.normal.append(gpa, rect);
        }
        return others;
    }

    fn deinit(others: *Others) void {
        others.all.deinit(gpa);
        others.normal.deinit(gpa);
    }
};

/// In the center if that is free, or else at the first free place.
fn automatic(window: *const c.WWindow, area: Area, start: Point, size: Size, others: Others) ?Point {
    // TODO: withFrame() was already used for the size
    if (freespace.center(area, withFrame(window, size))) |place| {
        if (freespace.isFree(.{ .x = place.x, .y = place.y, .w = size.w, .h = size.h }, others.all.items)) return place;
    }
    // TODO: this is the size of the area, and not where it ends
    const rest: Area = .{ .x1 = start.x, .y1 = start.y, .x2 = area.x2 - area.x1, .y2 = area.y2 - area.y1 };
    return freespace.firstFree(rest, size, others.all.items) orelse freespace.firstFree(rest, size, others.normal.items);
}

/// A bit below the last one, and to the right.
fn cascade(screen: *c.WScreen, area: Area, start: Point, size: Size) Point {
    const height = cast(c_int, c.WMFontHeight(screen.title_font)) + (c.wPreferences.window_title_clearance + c.TITLEBAR_EXTEND_SPACE) * 2;
    const title: i64 = @max(@min(height, c.wPreferences.window_title_max_height), c.wPreferences.window_title_min_height);
    const offset = title * screen.cascade_index;
    const place: Point = .{ .x = start.x + offset, .y = start.y + offset };
    if (place.x + size.w <= area.x2 and place.y + size.h <= area.y2) return place;
    screen.cascade_index = 0;
    return start;
}

fn random(start: i64, end: i64, size: i64) i64 {
    const places: i64 = @max(1, end - start - size);
    return start + @rem(c.rand(), places);
}

fn choose(window: *c.WWindow, area: Area, client: Size) error{OutOfMemory}!Point {
    const screen: *c.WScreen = window.screen_ptr;
    const origin = c.wPreferences.window_place_origin;
    const start: Point = .{ .x = @max(area.x1, origin.x), .y = @max(area.y1, origin.y) };
    const size = withFrame(window, client);
    const kind = c.wPreferences.window_placement;
    switch (kind) {
        c.WPM_SMART => {
            var others: Others = try .init(screen);
            defer others.deinit();
            return freespace.leastCovering(.{ .x1 = start.x, .y1 = start.y, .x2 = area.x2, .y2 = area.y2 }, size, others.normal.items);
        },
        c.WPM_CENTER, c.WPM_AUTO => {
            if (kind == c.WPM_CENTER) if (freespace.center(area, size)) |place| return place;
            var others: Others = try .init(screen);
            defer others.deinit();
            if (automatic(window, area, start, size, others)) |place| return place;
            // Nobody who wants this wants to place the window with the mouse
            screen.cascade_index += 1;
            return cascade(screen, area, start, size);
        },
        c.WPM_CASCADE => {
            defer screen.cascade_index += 1;
            return cascade(screen, area, start, size);
        },
        c.WPM_RANDOM => {
            const x = random(start.x, area.x2, size.w);
            return .{ .x = x, .y = random(start.y, area.y2, size.h) };
        },
        else => {
            var x: c_int = undefined;
            var y: c_int = undefined;
            c.InteractivePlaceWindow(window, &x, &y, @intCast(client.w), @intCast(client.h));
            return .{ .x = x, .y = y };
        },
    }
}

/// Moves it into the area. If it is too large, the start is what can be seen.
fn clip(place: i64, size: i64, start: i64, end: i64) c_int {
    // TODO: a negative sum counts as a large one
    const beyond = place + size > end or place + size < 0;
    return cast(c_int, @max(start, if (beyond) end - size else place));
}

export fn PlaceWindow(window: *c.WWindow, x: *c_int, y: *c_int, width: c_uint, height: c_uint) void {
    const screen: *c.WScreen = window.screen_ptr;
    const area = areaOf(screen, c.wGetHeadForPointerLocation(screen), true);
    const place = choose(window, area, .{ .w = width, .h = height }) catch common.oom();
    x.* = clip(place.x, width, area.x1, area.x2);
    y.* = clip(place.y, height, area.y1, area.y2);
}
