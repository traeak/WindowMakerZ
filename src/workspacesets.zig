//! Every monitor can have workspaces of its own. Those that belong to one monitor are a set:
//! one of them is visible at a time, whatever the other monitors show. If the monitors share
//! their workspaces, or if there is only one, there is one set.
//!
//! The place of a window and its workspace always belong to the same monitor. If the window
//! is moved to another monitor, it gets the workspace that is visible there. If it gets a
//! workspace of another monitor, it moves there.

const std = @import("std");
const appicons = @import("appicon.zig");
const common = @import("common.zig");
const freespace = @import("freespace.zig");
const geometry = @import("geometry.zig");
const heads = @import("heads.zig");
const maximize = @import("maximize.zig");
const monitors = @import("x11/monitors.zig");
const notifications = @import("notifications.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const xinerama = @import("xinerama.zig");
const gpa = common.gpa;
const Rect = freespace.Rect;

pub const Set = struct {
    /// The output of the monitor. Empty for the set that all monitors share.
    name: monitors.Name = @splat(0),
    /// Null while the monitor is not there. Another set has its workspaces then.
    head: ?c_int = null,
    /// Where the monitor is, or was.
    rect: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },
    current: c_int = 0,
    /// The one before.
    last: c_int = 0,
    /// The main icon of the clips of its workspaces.
    clip_icon: ?*appicons.AppIcon = null,

    pub fn isShared(set: *const Set) bool {
        return set.name[0] == 0;
    }

    pub fn nameText(set: *const Set) [:0]const u8 {
        return std.mem.sliceTo(@as([:0]const u8, set.name[0 .. set.name.len - 1 :0]), 0);
    }
};

/// Whether there is more than one now.
pub fn areSeveral(screen: *const screens.Screen) bool {
    var count: usize = 0;
    for (screen.workspace_sets.items) |set| {
        if (set.head != null) count += 1;
    }
    return count > 1;
}

/// The one with this name, also if its monitor is not there.
pub fn named(screen: *screens.Screen, name: []const u8) *Set {
    for (screen.workspace_sets.items) |set| {
        if (std.mem.eql(u8, set.nameText(), name)) return set;
    }
    const set = gpa.create(Set) catch common.oom();
    set.* = .{};
    const length = @min(name.len, set.name.len - 1);
    @memcpy(set.name[0..length], name[0..length]);
    screen.workspace_sets.append(gpa, set) catch common.oom();
    return set;
}

/// The one of this monitor.
pub fn ofHead(screen: *const screens.Screen, head: c_int) *Set {
    var other: ?*Set = null;
    for (screen.workspace_sets.items) |set| {
        const its = set.head orelse continue;
        if (its == head) return set;
        if (other == null) other = set;
    }
    return other orelse screen.active_set.?;
}

/// The one of the main monitor.
pub fn ofPrimary(screen: *const screens.Screen) *Set {
    return ofHead(screen, screen.xine_info.primary_head);
}

/// Its monitor, or the whole screen if there is only one set.
pub fn areaOf(screen: *const screens.Screen, set: *const Set) geometry.Rect {
    if (areSeveral(screen)) if (set.head) |head| return xinerama.wGetRectForHead(screen, head);
    return .{ .pos = .{ .x = 0, .y = 0 }, .size = .{ .width = @intCast(screen.scr_width), .height = @intCast(screen.scr_height) } };
}

/// The monitor that shows most of it, or null if none does.
fn headUnder(window: *const windows.Window) ?c_int {
    const core = window.frame.?.core;
    const rect: Rect = .{ .x = window.frame_x, .y = window.frame_y, .w = core.width, .h = core.height };
    return @intCast(heads.cover(xinerama.known(window.screen_ptr), rect).best orelse return null);
}

/// The monitor of its workspace. Null if that is all of them.
pub fn headOf(window: *const windows.Window) ?c_int {
    const screen = window.screen_ptr;
    return if (areSeveral(screen)) ofWindow(window).head else null;
}

/// Where the icon of a program belongs: the leader of its windows may have no place itself.
pub fn headOfProgram(maybe: ?*const windows.Window) c_int {
    const leader = maybe orelse return 0;
    const screen = leader.screen_ptr;
    if (areSeveral(screen)) if (objects.wApplicationOf(leader.main_window)) |application| {
        const number = @min(application.last_workspace, screen.workspaceCount() - 1);
        if (workspaces.at(screen, number).set.head) |head| {
            // When a monitor has gone, the icons may move before update()
            if (head < xinerama.wXineramaHeads(screen)) return head;
        }
    };
    return xinerama.wGetHeadForWindow(leader);
}

fn ofWindow(window: *const windows.Window) *Set {
    return workspaces.at(window.screen_ptr, window.frame.?.workspace).set;
}

/// The window was moved: it gets the workspace of the monitor where it is now.
pub fn followPlace(window: *windows.Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    if (!areSeveral(screen) or window.flags.changing_workspace) return;
    // One that nobody sees moves when it is shown
    if (!workspaces.isOnVisible(window)) return;
    const set = ofHead(screen, headUnder(window) orelse return);
    if (set == ofWindow(window)) return;
    window.frame.?.workspace = @intCast(set.current);
    if (objects.wApplicationOf(window.main_window)) |application| application.last_workspace = set.current;
    notifications.changed_workspace.tell(window);
    if (window.flags.focused) setActive(screen, set);
}

/// The window got a workspace: it moves to the monitor of that.
pub fn followWorkspace(window: *windows.Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    const head = ofWindow(window).head orelse return;
    if (ofWindow(window).isShared() or headUnder(window) == head) return;
    // With one monitor, a window may be outside because the user wants that
    if (!areSeveral(screen) and workspaces.at(screen, window.frame.?.workspace).home.head != null) return;
    maximize.moveToMonitor(window, head);
}

/// Where the user does something.
pub fn setActive(screen: *screens.Screen, set: *Set) void {
    if (screen.active_set == set) return;
    screen.active_set = set;
    workspaces.updateMenus(screen);
    notifications.workspace_changed.tell(screen);
}

/// A key or a button was pressed with the pointer at this place.
pub fn userIsAt(screen: *screens.Screen, x: c_int, y: c_int) void {
    if (areSeveral(screen)) setActive(screen, ofHead(screen, xinerama.wGetHeadForPoint(screen, .{ .x = x, .y = y })));
}

/// The monitors or the settings have changed. Returns whether windows have to appear or to
/// go because of that.
pub fn update(screen: *screens.Screen) bool {
    const known = &screen.xine_info;
    const own = preferences.separate_workspaces and known.names.len > 0;
    const main: usize = @intCast(@max(0, known.primary_head));
    const before = screen.active_set;
    for (screen.workspace_sets.items) |set| set.head = null;
    if (own) {
        for (known.names, known.rects, 0..) |*name, rect, i| {
            const set = named(screen, std.mem.sliceTo(name, 0));
            set.head = @intCast(i);
            moveWith(screen, set, heads.rectOf(rect));
        }
    } else named(screen, "").head = 0;

    // Those of a monitor that is gone go to the main one, and come back with it
    const main_set = ofHead(screen, @intCast(main));
    if (screen.active_set == null or screen.active_set.?.head == null) screen.active_set = main_set;
    // If the monitors share them now, or not anymore, the user stays on the same workspace
    if (before) |old| if (old != screen.active_set and (old.isShared() or !own) and old.current < screen.workspaceCount()) {
        const home = workspaces.at(screen, old.current).home;
        if (home.head != null) screen.active_set = home;
        screen.active_set.?.current = old.current;
    };
    var has_changed = false;
    for (workspaces.all(screen)) |workspace| {
        // It was made while the monitors shared them
        if (own and workspace.home.isShared()) workspace.home = main_set;
        const set = if (workspace.home.head != null) workspace.home else main_set;
        if (workspace.set != set) has_changed = true;
        workspace.set = set;
    }
    for (0..screen.workspace_sets.items.len) |i| {
        const set = screen.workspace_sets.items[i];
        if (set.head == null) continue;
        if (workspaces.firstOf(screen, set) == null) {
            _ = workspaces.makeIn(screen, set);
            has_changed = true;
        }
        const first = workspaces.firstOf(screen, set) orelse continue;
        if (!has(screen, set, set.current)) set.current = first;
        if (!has(screen, set, set.last)) set.last = set.current;
    }
    return has_changed;
}

fn has(screen: *const screens.Screen, set: *const Set, number: c_int) bool {
    return number >= 0 and number < screen.workspaceCount() and workspaces.at(screen, number).set == set;
}

/// The monitor may be at another place now. Its windows come along, also those on workspaces
/// that nobody sees.
fn moveWith(screen: *screens.Screen, set: *Set, rect: Rect) void {
    const old = set.rect;
    set.rect = rect;
    if (old.w == 0 or (old.x == rect.x and old.y == rect.y)) return;
    if (set.clip_icon) |icon| {
        icon.x_pos += common.cast(c_int, rect.x - old.x);
        icon.y_pos += common.cast(c_int, rect.y - old.y);
    }
    var next: ?*windows.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (workspaces.at(screen, window.frame.?.workspace).home != set) continue;
        const core = window.frame.?.core;
        const middle: freespace.Point = .{ .x = window.frame_x + @divTrunc(core.width, 2), .y = window.frame_y + @divTrunc(core.height, 2) };
        if (middle.x < old.x or middle.x >= old.x + old.w or middle.y < old.y or middle.y >= old.y + old.h) continue;
        maximize.moveBy(window, common.cast(c_int, rect.x - old.x), common.cast(c_int, rect.y - old.y));
    }
}
