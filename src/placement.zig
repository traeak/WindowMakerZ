//! Where new windows and icons go.

const std = @import("std");
const common = @import("common.zig");
const Levels = @import("levels.zig").Levels;
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const framewin = @import("framewin.zig");
const freespace = @import("freespace.zig");
const handplacement = @import("handplacement.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const x11_window_zig = @import("x11/window.zig");
const windowlevels = @import("windowlevels.zig");
const windows = @import("window.zig");
const xinerama = @import("xinerama.zig");
const appicons = @import("appicon.zig");
const icons = @import("icon.zig");
const Area = freespace.Area;
const Point = freespace.Point;
const Rect = freespace.Rect;
const Size = freespace.Size;

/// What two sections of a line have in common.
pub fn calcIntersectionLength(p1: c_int, l1: c_int, p2: c_int, l2: c_int) c_int {
    return @intCast(freespace.commonLength(p1, l1, p2, l2));
}

fn areaOf(screen: *screens.Screen, head: c_int, without_icons: bool) Area {
    const area = xinerama.wGetUsableAreaForHead(screen, head, null, @intFromBool(without_icons));
    return .{ .x1 = area.x1, .y1 = area.y1, .x2 = area.x2, .y2 = area.y2 };
}

// Icons

fn isHere(window: *const windows.Window, workspace: c_int) bool {
    return window.frame.*.workspace == workspace or window.flags.omnipresent or
        common.hasAttribute(window, "omnipresent") or preferences.sticky_icons != 0;
}

/// Null if it is not an icon, and has none that the user has moved.
fn iconPosition(object: *const x11_window_zig.Core, workspace: c_int) ?Point {
    const parent = object.descriptor.parent;
    switch (object.descriptor.parent_type) {
        .app_icon => {
            const icon: *const appicons.AppIcon = @ptrCast(@alignCast(parent));
            return if (icon.docked) null else .{ .x = icon.x_pos, .y = icon.y_pos };
        },
        .miniwindow => {
            const icon: *const icons.Icon = @ptrCast(@alignCast(parent));
            const owner: *const windows.Window = icon.owner;
            return if (isHere(owner, workspace) and icon.mapped) .{ .x = owner.icon_x, .y = owner.icon_y } else null;
        },
        .window => {
            const window: *const windows.Window = @ptrCast(@alignCast(parent));
            return if (window.flags.icon_moved and isHere(window, workspace)) .{ .x = window.icon_x, .y = window.icon_y } else null;
        },
        else => return null,
    }
}

/// The screen consists of slots with the size of an icon. An icon that is between
/// them needs more than one.
fn isTaken(screen: *screens.Screen, area: Area, size: i64, place: Point) bool {
    var cores = Levels.of(screen).fromTop();
    while (cores.next()) |object| {
        const icon = iconPosition(object, screen.current_workspace) orelse continue;
        if (icon.x < area.x1 - size or icon.x > area.x2 or icon.y < area.y1 - size or icon.y > area.y2) continue;
        if (usesSlot(icon.x, place.x, size) and usesSlot(icon.y, place.y, size)) return true;
    }
    return false;
}

fn usesSlot(icon: i64, place: i64, size: i64) bool {
    const slot = @divTrunc(place, size);
    return @divTrunc(icon, size) == slot or @divTrunc(icon + @divTrunc(size, 2), size) == slot;
}

pub fn PlaceIcon(screen: *screens.Screen, x: *c_int, y: *c_int, head: c_int) void {
    const size: i64 = preferences.icon_size;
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
fn freeSlot(screen: *screens.Screen, area: Area, size: i64) ?Point {
    const yard = preferences.icon_yard;
    const vertical = yard & preferences.yard.vertical != 0;
    const columns = @divTrunc(area.x2 - area.x1, size);
    const rows = @divTrunc(area.y2 - area.y1, size);
    var line: i64 = 0;
    while (line < if (vertical) columns else rows) : (line += 1) {
        var i: i64 = 0;
        while (i < if (vertical) rows else columns) : (i += 1) {
            const column, const row = if (vertical) .{ line, i } else .{ i, line };
            const place: Point = .{
                .x = if (yard & preferences.yard.right != 0) area.x2 - size * (column + 1) else area.x1 + size * column,
                .y = if (yard & preferences.yard.top != 0) area.y1 + size * row else area.y2 - size * (row + 1),
            };
            if (!isTaken(screen, area, size, place)) return place;
        }
    }
    return null;
}

// Windows

/// Together with what the window manager puts around it.
fn withFrame(window: *const windows.Window, size: Size) Size {
    var all = size;
    if (window.frame) |frame| {
        all.h += @as(i64, frame.*.top_width) + frame.*.bottom_width;
    } else {
        if (common.hasTitlebar(window)) all.h += framewin.newTitleHeight(window.screen_ptr);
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

    fn init(screen: *const screens.Screen) error{OutOfMemory}!Others {
        var others: Others = .{};
        errdefer others.deinit();
        var first: ?*const windows.Window = screen.focused_window;
        while (first) |window| first = window.prev orelse break;
        var next = first;
        while (next) |window| : (next = window.next) {
            const flags = window.flags;
            const frame: *const framewin.Frame = window.frame;
            if (!flags.mapped and !(flags.shaded and frame.workspace == screen.current_workspace and !flags.miniaturized and !flags.hidden)) continue;
            const core: *const x11_window_zig.Core = frame.core;
            const rect: Rect = .{ .x = window.frame_x, .y = window.frame_y, .w = core.width, .h = core.height };
            try others.all.append(gpa, rect);
            if (core.stacking.*.window_level >= windowlevels.normal) try others.normal.append(gpa, rect);
        }
        return others;
    }

    fn deinit(others: *Others) void {
        others.all.deinit(gpa);
        others.normal.deinit(gpa);
    }
};

/// In the center if that is free, or else at the first free place.
fn automatic(area: Area, start: Point, size: Size, others: Others) ?Point {
    if (freespace.center(area, size)) |place| {
        if (freespace.isFree(.{ .x = place.x, .y = place.y, .w = size.w, .h = size.h }, others.all.items)) return place;
    }
    const rest: Area = .{ .x1 = start.x, .y1 = start.y, .x2 = area.x2, .y2 = area.y2 };
    return freespace.firstFree(rest, size, others.all.items) orelse freespace.firstFree(rest, size, others.normal.items);
}

/// A bit below the last one, and to the right.
fn cascade(screen: *screens.Screen, area: Area, start: Point, size: Size) Point {
    const offset = @as(i64, framewin.newTitleHeight(screen)) * screen.cascade_index;
    const place: Point = .{ .x = start.x + offset, .y = start.y + offset };
    if (place.x + size.w <= area.x2 and place.y + size.h <= area.y2) return place;
    screen.cascade_index = 0;
    return start;
}

fn random(start: i64, end: i64, size: i64) i64 {
    const places: i64 = @max(1, end - start - size);
    return start + @rem(c.rand(), places);
}

fn choose(window: *windows.Window, area: Area, client: Size) error{OutOfMemory}!Point {
    const screen: *screens.Screen = window.screen_ptr;
    const origin = preferences.window_place_origin;
    const start: Point = .{ .x = @max(area.x1, origin.x), .y = @max(area.y1, origin.y) };
    const size = withFrame(window, client);
    const kind = preferences.window_placement;
    switch (kind) {
        preferences.placement.smart => {
            var others: Others = try .init(screen);
            defer others.deinit();
            return freespace.leastCovering(.{ .x1 = start.x, .y1 = start.y, .x2 = area.x2, .y2 = area.y2 }, size, others.normal.items);
        },
        preferences.placement.center, preferences.placement.auto => {
            if (kind == preferences.placement.center) if (freespace.center(area, size)) |place| return place;
            var others: Others = try .init(screen);
            defer others.deinit();
            if (automatic(area, start, size, others)) |place| return place;
            // Nobody who wants this wants to place the window with the mouse
            screen.cascade_index += 1;
            return cascade(screen, area, start, size);
        },
        preferences.placement.cascade => {
            defer screen.cascade_index += 1;
            return cascade(screen, area, start, size);
        },
        preferences.placement.random => {
            const x = random(start.x, area.x2, size.w);
            return .{ .x = x, .y = random(start.y, area.y2, size.h) };
        },
        else => return handplacement.ask(window, client),
    }
}

/// Moves it into the area. If it is too large, the start is what can be seen.
fn clip(place: i64, size: i64, start: i64, end: i64) c_int {
    return cast(c_int, @max(start, @min(place, end - size)));
}

pub fn PlaceWindow(window: *windows.Window, x: *c_int, y: *c_int, width: c_uint, height: c_uint) void {
    const screen: *screens.Screen = window.screen_ptr;
    const area = areaOf(screen, xinerama.wGetHeadForPointerLocation(screen), true);
    const place = choose(window, area, .{ .w = width, .h = height }) catch common.oom();
    x.* = clip(place.x, width, area.x1, area.x2);
    y.* = clip(place.y, height, area.y1, area.y2);
}
