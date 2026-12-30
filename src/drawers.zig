//! Drawers are rows of icons beside the dock. The columns of their icons are 1, 2, 3 and so on,
//! or -1, -2, -3 if the dock is on the right.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const dock_file = @import("dock.zig");
const icon_zig = @import("icon.zig");
const slots = @import("dockslots.zig");
const places = @import("slots.zig");
const slide_zig = @import("slide.zig");
const appicons = @import("appicon.zig");
const wdefaults = @import("wdefaults.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;

const AppIcon = dock_file.AppIcon;
const Dock = dock_file.Dock;
const Screen = dock_file.Screen;
const coreOf = dock_file.coreOf;
const iconSize = dock_file.iconSize;
const iconsOf = dock_file.iconsOf;
const mainIcon = dock_file.mainIcon;
const position = dock_file.position;
const programsOf = dock_file.programsOf;

/// A list of them.
pub const Chain = extern struct {
    adrawer: [*c]dock_file.Dock,
    next: [*c]Chain,
};

/// All drawers.
pub const Iterator = struct {
    link: ?*Chain,

    pub fn all(screen: *const Screen) Iterator {
        return .{ .link = screen.drawers };
    }

    /// Those that belong to it: none if it is not the dock itself.
    pub fn of(dock: *const Dock) Iterator {
        return if (dock.type == dock_file.kinds.dock) .all(dock.screen_ptr) else .{ .link = null };
    }

    pub fn next(iterator: *Iterator) ?*Dock {
        const link = iterator.link orelse return null;
        iterator.link = link.next;
        return link.adrawer;
    }
};

pub fn append(screen: *Screen, drawer: *Dock) void {
    var link: *[*c]Chain = &screen.drawers;
    while (link.* != null) link = &link.*.*.next;
    const new = gpa.create(Chain) catch common.oom();
    new.* = .{ .adrawer = drawer, .next = null };
    link.* = new;
    screen.drawer_count += 1;
}

fn remove(screen: *Screen, drawer: *Dock) void {
    var link: *[*c]Chain = &screen.drawers;
    while (link.* != null) : (link = &link.*.*.next) if (link.*.*.adrawer == @as([*c]Dock, drawer)) {
        const found = link.*;
        link.* = found.*.next;
        gpa.destroy(@as(*Chain, found));
        screen.drawer_count -= 1;
        return;
    };
}

/// Valid until the next call.
pub fn newName(screen: *const Screen) [*:0]const u8 {
    const static = struct {
        var buffer: [128]u8 = undefined;
    };
    for (0..128) |i| {
        const name = std.fmt.bufPrintSentinel(&static.buffer, "Drawer{d}", .{i}, 0) catch unreachable;
        var others: Iterator = .all(screen);
        while (others.next()) |drawer| {
            if (std.mem.orderZ(u8, mainIcon(drawer).wm_instance, name) == .eq) break;
        } else return name;
    }
    common.warning(@src(), "all names for drawers are in use", .{});
    return @ptrCast(&static.buffer);
}

pub fn isMainIcon(icon: *const AppIcon) bool {
    const dock: *const Dock = icon.dock orelse return false;
    return dock.type == dock_file.kinds.drawer and mainIcon(dock) == icon;
}

pub fn wIsADrawer(icon: ?*const AppIcon) c_int {
    return @intFromBool(isMainIcon(icon orelse return 0));
}

/// The drawer that is there instead of an icon of the dock.
pub fn inRow(screen: *const Screen, row: c_int) ?*Dock {
    var others: Iterator = .all(screen);
    while (others.next()) |drawer| if (drawer.y_pos -% screen.dock.*.y_pos == row *% iconSize()) return drawer;
    return null;
}

fn isFree(dock: *const Dock, row: c_int) bool {
    for (iconsOf(dock)) |maybe| if (maybe) |icon| if (icon.yindex == row) return false;
    var others: Iterator = .of(dock);
    while (others.next()) |drawer| if (@divTrunc(drawer.y_pos -% dock.y_pos, iconSize()) == row) return false;
    return slots.isOnScreen(dock.screen_ptr, dock.x_pos, position(dock.y_pos, row));
}

/// Below the main icon, or else above.
fn freeRow(dock: *const Dock) ?c_int {
    for ([_]c_int{ 1, -1 }) |direction| {
        var i: c_int = 1;
        while (i < dock.max_icons) : (i += 1) if (isFree(dock, direction * i)) return direction * i;
    }
    return null;
}

/// Nothing happens if there is no room.
pub fn add(screen: *Screen) void {
    const dock: *Dock = screen.dock;
    if (dock.icon_count + screen.drawer_count >= dock.max_icons) return;
    const row = freeRow(dock) orelse return;

    const drawer = dock_file.wDockCreate(screen, dock_file.kinds.drawer, null);
    drawer.lowered = dock.lowered;
    drawer.auto_raise_lower = dock.auto_raise_lower;
    dock_file.useLevel(drawer, mainIcon(drawer));
    dock_file.move(drawer, dock.x_pos, position(dock.y_pos, row));
}

/// A single icon goes to the place of the drawer in the dock.
pub fn destroy(drawer: *Dock) void {
    const screen: *Screen = drawer.screen_ptr;
    const main = mainIcon(drawer);
    wdefaults.wDefaultPurgeInfo(main.wm_instance, main.wm_class);

    var icons: std.ArrayList(*AppIcon) = .empty;
    defer icons.deinit(gpa);
    for (programsOf(drawer)) |maybe| if (maybe) |icon| icons.append(gpa, icon) catch common.oom();
    if (icons.items.len == 1) {
        const icon = icons.items[0];
        // It may have to ask for the command, and the program may end meanwhile
        common.retain(icon);
        defer common.release(icon);
        const row = @divTrunc(drawer.y_pos -% screen.dock.*.y_pos, iconSize());
        if (dock_file.wDockMoveIconBetweenDocks(drawer, screen.dock, icon, 0, row) != 0) {
            cores.wCoreMove(coreOf(icon), drawer.x_pos, drawer.y_pos);
            cores.wCoreMap(coreOf(icon));
        } else if (!icon.destroyed) dock_file.takeAllOut(drawer, icons.items);
    } else if (icons.items.len > 0) dock_file.takeAllOut(drawer, icons.items);

    appicons.wAppIconDestroy(main);
    remove(screen, drawer);
    if (screen.attracting_drawer == @as([*c]Dock, drawer)) screen.attracting_drawer = null;
    dock_file.free(drawer);
}

/// They open to the other side now.
pub fn swap(screen: *Screen, x: c_int) void {
    if (screen.drawer_tile != null) c.RReleaseImage(screen.drawer_tile);
    screen.drawer_tile = dock_file.wDrawerMakeTile(screen, screen.icon_tile);

    var others: Iterator = .all(screen);
    while (others.next()) |drawer| {
        drawer.on_right_side = screen.dock.*.on_right_side;
        drawer.x_pos = x;
        for (iconsOf(drawer)) |maybe| if (maybe) |icon| {
            useSide(drawer, icon);
            icon.x_pos = position(x, icon.xindex);
            // With the new tile
            if (icon == mainIcon(drawer)) icon_zig.wIconUpdate(icon.icon);
            cores.wCoreMove(coreOf(icon), icon.x_pos, icon.y_pos);
        };
    }
}

pub fn useSide(drawer: *const Dock, icon: *AppIcon) void {
    icon.xindex = inColumn(drawer, @abs(icon.xindex));
}

fn inColumn(drawer: *const Dock, distance: u16) c_short {
    const column: c_short = @bitCast(distance);
    return if (drawer.on_right_side) -%column else column;
}

// The icons in them

/// Where the icon is that is moved. If it was not in the drawer before, there is one more now.
pub fn columnOfHole(drawer: *const Dock, moving: *const AppIcon, was_there: bool) c_int {
    const count = if (was_there) drawer.icon_count - 1 else drawer.icon_count;
    var sum: c_int = 0;
    for (programsOf(drawer)) |maybe| if (maybe) |icon| {
        if (icon != moving) sum += icon.xindex;
    };
    const hole = places.missingColumn(count, drawer.on_right_side, sum);
    if (hole == 0 or @abs(hole) > count) common.warning(@src(), "wrong column %d of an icon in a drawer with %d icons", .{ hole, count });
    return hole;
}

/// By one place. They have to be side by side.
pub fn slide(icons: []const *AppIcon, to_left: bool) void {
    if (icons.len == 0) return;
    const step: c_short = if (to_left) -1 else 1;
    var leftmost = icons[0];
    for (icons) |icon| if (icon.xindex < leftmost.xindex) {
        leftmost = icon;
    };
    const windows = gpa.alloc(c.Window, icons.len) catch common.oom();
    defer gpa.free(windows);
    for (icons) |icon| windows[@intCast(icon.xindex - leftmost.xindex)] = coreOf(icon).window;

    const from = leftmost.x_pos;
    for (icons) |icon| {
        icon.xindex += step;
        icon.x_pos = position(icon.x_pos, step);
    }
    slide_zig.slide_windows(windows.ptr, cast(c_int, icons.len), from, leftmost.y_pos, leftmost.x_pos, leftmost.y_pos);
}

pub fn wSlideAppicons(icons: [*]const *AppIcon, count: c_int, to_left: c_int) void {
    if (count > 0) slide(icons[0..@intCast(count)], to_left != 0);
}

/// Those that are further away than this.
fn slideBehind(drawer: *Dock, column: c_int) void {
    var behind: std.ArrayList(*AppIcon) = .empty;
    defer behind.deinit(gpa);
    for (programsOf(drawer)) |maybe| if (maybe) |icon| {
        if (@abs(icon.xindex) > @abs(column)) behind.append(gpa, icon) catch common.oom();
    };
    slide(behind.items, !drawer.on_right_side);
}

/// The icon that is moved is not above the drawer any more.
pub fn wDrawerFillTheGap(drawer: *Dock, moving: *AppIcon, was_there: c.Bool) void {
    const hole = columnOfHole(drawer, moving, was_there != 0);
    var behind: std.ArrayList(*AppIcon) = .empty;
    defer behind.deinit(gpa);
    for (programsOf(drawer)) |maybe| if (maybe) |icon| {
        if (icon != moving and @abs(icon.xindex) > @abs(hole)) behind.append(gpa, icon) catch common.oom();
    };
    slide(behind.items, !drawer.on_right_side);
}

/// After some have been removed.
pub fn closeGaps(drawer: *Dock) void {
    var column: c_int = 0;
    for (programsOf(drawer)) |maybe| if (maybe) |icon| {
        column = @max(column, cast(c_int, @abs(icon.xindex)));
    };
    while (column > 0) : (column -= 1) {
        for (programsOf(drawer)) |maybe| {
            if (maybe) |icon| if (@abs(icon.xindex) == column) break;
        } else slideBehind(drawer, column);
    }
}

/// The saved state may have gaps, because an icon that had no command was left out, or two icons
/// at the same place. Everything else expects them to be numbered.
pub fn number(drawer: *Dock) void {
    var icons: std.ArrayList(*AppIcon) = .empty;
    defer icons.deinit(gpa);
    for (programsOf(drawer)) |maybe| if (maybe) |icon| icons.append(gpa, icon) catch common.oom();
    std.sort.insertion(*AppIcon, icons.items, {}, isCloser);
    for (icons.items, 1..) |icon, i| {
        icon.xindex = inColumn(drawer, @intCast(i));
        icon.yindex = 0;
        icon.x_pos = position(drawer.x_pos, icon.xindex);
        icon.y_pos = drawer.y_pos;
        cores.wCoreMove(coreOf(icon), icon.x_pos, icon.y_pos);
    }
}

fn isCloser(_: void, one: *AppIcon, other: *AppIcon) bool {
    return @abs(one.xindex) < @abs(other.xindex);
}
