//! Where an icon can go in the dock, a clip or a drawer.

const std = @import("std");
const common = @import("common.zig");
const dock_file = @import("dock.zig");
const drawers = @import("drawers.zig");
const geometry = @import("geometry.zig");
const preferences = @import("preferences.zig");
const slots = @import("slots.zig");
const xinerama = @import("xinerama.zig");
const appicons = @import("appicon.zig");
const c = common.c;
const gpa = common.gpa;
const cast = common.cast;

const AppIcon = dock_file.AppIcon;
const Dock = dock_file.Dock;
const Screen = dock_file.Screen;
const Place = slots.Place;
const iconSize = dock_file.iconSize;
const iconsOf = dock_file.iconsOf;
const position = dock_file.position;

pub fn rectAt(x: c_int, y: c_int) geometry.Rect {
    const size = cast(c_uint, iconSize());
    return .{ .pos = .{ .x = x, .y = y }, .size = .{ .width = size, .height = size } };
}

/// The whole icon.
pub fn isOnScreen(screen: *Screen, x: c_int, y: c_int) bool {
    var flags: c_int = undefined;
    _ = xinerama.wGetRectPlacementInfo(screen, rectAt(x, y), &flags);
    return flags & (xinerama.is_dead | xinerama.is_partial) == 0;
}

/// The closest one.
fn placeOf(offset: c_int) c_int {
    const half = @divTrunc(iconSize(), 2);
    return @divTrunc(if (offset < 0) offset -% half else offset +% half, iconSize());
}

/// Where an icon would go that is moved to this position. The place has to be free, or one that
/// is there already can move away. Leaves the place alone if there is none.
pub fn wDockSnapIcon(dock: *Dock, icon: *AppIcon, x: c_int, y: c_int, column: *c_int, row: *c_int, redocking: c_int) c.Bool {
    if (preferences.flags.noupdates) return c.False;
    const stays = redocking != 0;
    if (!stays and dock.icon_count >= dock.max_icons) return c.False;

    const wanted: Place = .{ .x = placeOf(x -% dock.x_pos), .y = placeOf(y -% dock.y_pos) };
    if (!isOnScreen(dock.screen_ptr, position(dock.x_pos, wanted.x), position(dock.y_pos, wanted.y))) return c.False;
    const found = switch (dock.type) {
        dock_file.kinds.dock => inDock(dock, icon, wanted, stays, y),
        dock_file.kinds.clip => inClip(dock, icon, wanted, stays),
        else => inDrawer(dock, icon, wanted, stays),
    } orelse return c.False;
    column.* = found.x;
    row.* = found.y;
    return c.True;
}

/// Also for the main icon of a drawer.
fn inDock(dock: *Dock, icon: *AppIcon, wanted: Place, stays: bool, y: c_int) ?Place {
    const is_above = wanted.x == 0;
    if (icon.dock != @as([*c]Dock, dock) and !is_above and !drawers.isMainIcon(icon)) return null;
    if (!stays and !is_above) return null;
    // The drawer gets it
    if (drawers.inRow(dock.screen_ptr, wanted.y) != null) return null;

    const other = for (iconsOf(dock)) |maybe| {
        if (maybe) |other| if (other.yindex == wanted.y) break other;
    } else null;
    if (!stays) return if (other == null) wanted else null;

    if (@abs(wanted.x) > c.DOCK_DETTACH_THRESHOLD) return null;
    if (other == null or other == icon) return .{ .x = 0, .y = wanted.y };
    const below_first = wanted.y *% iconSize() < y +% @divTrunc(iconSize(), 2) -% dock.y_pos;
    const rows: Rows = .{ .dock = dock, .icon = icon };
    return .{ .x = 0, .y = slots.closestRow(wanted.y, c.DOCK_DETTACH_THRESHOLD, below_first, rows) orelse return null };
}

const Rows = struct {
    dock: *Dock,
    icon: *AppIcon,

    pub fn isFree(rows: Rows, row: c_int) bool {
        const dock = rows.dock;
        if (!isOnScreen(dock.screen_ptr, dock.x_pos, position(dock.y_pos, row))) return false;
        for (iconsOf(dock)) |maybe| if (maybe) |other| {
            if (other.yindex != row) continue;
            if (other != rows.icon) return false;
            break;
        };
        return drawers.inRow(dock.screen_ptr, row) == null;
    }
};

/// Beside another one.
fn inClip(clip: *Dock, icon: *AppIcon, wanted: Place, stays: bool) ?Place {
    const screen: *Screen = clip.screen_ptr;
    const all = screen.workspaces[0..@intCast(screen.workspace_count)];
    const current: usize = @intCast(screen.current_workspace);
    const workspaces = if (icon.omnipresent) all else all[current..][0..1];

    var has_neighbour = false;
    var there: ?*AppIcon = null;
    for (workspaces) |workspace| {
        const other_clip: *Dock = workspace.*.clip orelse continue;
        for (iconsOf(other_clip)) |maybe| if (maybe) |other| {
            const distance = @max(@abs(other.xindex - wanted.x), @abs(other.yindex - wanted.y));
            if (distance == 0 and there == null) there = other;
            if (distance <= c.CLIP_ATTACH_VICINITY and other != icon) has_neighbour = true;
        };
    }
    if (!has_neighbour) return null;
    return if (there == null or (stays and there == icon)) wanted else null;
}

/// The others make room for it.
fn inDrawer(drawer: *Dock, icon: *AppIcon, wanted: Place, stays: bool) ?Place {
    const is_left = drawer.on_right_side;
    const wanted_distance = cast(c_int, @abs(wanted.x));
    if (wanted.y != 0 or wanted_distance - drawer.icon_count > c.DOCK_DETTACH_THRESHOLD) return null;
    if (if (is_left) wanted.x > 0 else wanted.x < 0) return null;

    // Without the main icon, but with this one
    const count = if (stays) drawer.icon_count - 1 else drawer.icon_count;
    const distance = @min(@max(wanted_distance, 1), count);
    const column = if (is_left) -distance else distance;
    const hole = drawers.columnOfHole(drawer, icon, stays);
    var between: std.ArrayList(*AppIcon) = .empty;
    defer between.deinit(gpa);
    for (dock_file.programsOf(drawer)) |maybe| if (maybe) |other| {
        if (other == icon) continue;
        const at: c_int = other.xindex;
        if ((column <= at and at < hole) or (hole < at and at <= column)) between.append(gpa, other) catch common.oom();
    };
    drawers.slide(between.items, hole < column);
    return .{ .x = column, .y = 0 };
}

/// For one that has no place yet. Leaves the place alone if all are taken.
pub fn wDockFindFreeSlot(dock: *Dock, column: *c_int, row: *c_int) c.Bool {
    const found = freePlace(dock) orelse return c.False;
    column.* = found.x;
    row.* = found.y;
    return c.True;
}

fn freePlace(dock: *Dock) ?Place {
    const screen: *Screen = dock.screen_ptr;
    if (dock.type == dock_file.kinds.drawer) {
        if (dock.icon_count >= dock.max_icons) return null;
        return .{ .x = if (dock.on_right_side) -dock.icon_count else dock.icon_count, .y = 0 };
    }
    // Those that are on all workspaces are only in the clip of the current one
    const is_other_clip = dock.type == dock_file.kinds.clip and dock != dock_file.currentClip(screen);
    const others = if (is_other_clip) screen.global_icon_count else 0;
    if (dock.icon_count + others >= dock.max_icons) return null;

    var taken: std.ArrayList(Place) = .empty;
    defer taken.deinit(gpa);
    for (iconsOf(dock)) |maybe| if (maybe) |icon| taken.append(gpa, .{ .x = icon.xindex, .y = icon.yindex }) catch common.oom();
    var next: ?*appicons.Chain = screen.global_icons;
    while (next) |link| : (next = link.next) taken.append(gpa, .{ .x = link.aicon.*.xindex, .y = link.aicon.*.yindex }) catch common.oom();

    const size = iconSize();
    if (dock.type == dock_file.kinds.clip) {
        const has_dock_right = !preferences.flags.nodock and screen.dock != null and screen.dock.*.on_right_side;
        const width = @max(if (has_dock_right) screen.scr_width - size else screen.scr_width, dock.x_pos);
        if (slots.Corner.at(dock.x_pos, dock.y_pos, width - size, screen.scr_height - size)) |corner| {
            const columns = @min(dock.max_icons, @divTrunc(screen.scr_width, size));
            const rows = @min(dock.max_icons, @divTrunc(screen.scr_height, size));
            if (corner.freePlace(taken.items, columns, rows)) |place| return place;
        }
    }
    return slots.freePlaceAround(taken.items, dock.max_icons, @as(Around, .{ .dock = dock }));
}

const Around = struct {
    dock: *const Dock,

    pub fn isOnScreen(around: Around, place: Place) bool {
        const dock = around.dock;
        return dockslots.isOnScreen(dock.screen_ptr, position(dock.x_pos, place.x), position(dock.y_pos, place.y));
    }
};

const dockslots = @This();
