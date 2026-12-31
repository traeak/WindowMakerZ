//! The workspaces: how they come and go, the change from one to another, their menus and their
//! state in the session.

const std = @import("std");
const common = @import("common.zig");
const dialogs = @import("dialogs.zig");
const notifications = @import("notifications.zig");
const pagerinfo = @import("pagerinfo.zig");
const plist = @import("plist.zig");
const dockstate = @import("dockstate.zig");
const focus = @import("focus.zig");
const input = @import("x11/input.zig");
const PropList = @import("base").proplist.PropList;
const shortcuts = @import("shortcuts.zig");
const workspacemap = @import("workspacemap.zig");
const arrange = @import("arrange.zig");
const backgrounds = @import("backgrounds.zig");
const cores = @import("x11/window.zig");
const docks = @import("dock.zig");
const events = @import("x11/events.zig");
const global = @import("global.zig");
const iconpaint = @import("iconpaint.zig");
const icons = @import("icon.zig");
const keybindings = @import("keybindings.zig");
const menupaint = @import("menupaint.zig");
const menus = @import("menu.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const savedstates = @import("savedstates.zig");
const screens = @import("screen.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const monitors = @import("x11/monitors.zig");
const workspacename = @import("workspacename.zig");
const workspacesets = @import("workspacesets.zig");
const xinerama = @import("xinerama.zig");
const Set = workspacesets.Set;
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const tr = common.tr;
const isOmnipresent = common.isOmnipresent;

pub const Workspace = struct {
    name: [*:0]u8,
    /// Null if there are no clips.
    clip: ?*docks.Dock,
    /// The monitor that shows it.
    set: *Set,
    /// The one that it belongs to. Its monitor may not be there now.
    home: *Set,
    /// How it looked last, for the workspace map.
    map: ?*c.RImage = null,
};

/// The menus begin with these, then come the workspaces.
const Command = enum(usize) { new, destroy_last, last_used };
const first_in_menu = 3;

const longest_name = c.MAX_WORKSPACENAME_WIDTH;

pub fn all(screen: *const screens.Screen) []*Workspace {
    return screen.workspaces.items;
}

pub fn at(screen: *const screens.Screen, number: c_int) *Workspace {
    return screen.workspaces.items[@intCast(number)];
}

pub fn currentOf(screen: *const screens.Screen) *Workspace {
    return at(screen, active(screen));
}

// Other files do not look at the numbers in the screen. They ask one of these questions

/// Where the user is. Commands without a window mean this one.
pub fn active(screen: *const screens.Screen) c_int {
    return if (screen.active_set) |set| set.current else 0;
}

/// The one before.
pub fn last(screen: *const screens.Screen) c_int {
    return if (screen.active_set) |set| set.last else 0;
}

/// Whether one can see it now.
pub fn isVisible(screen: *const screens.Screen, number: c_int) bool {
    // There may be none yet, or not so many anymore
    if (number < 0 or number >= screen.workspaceCount()) return number == active(screen);
    return at(screen, number).set.current == number;
}

/// Whether one can see the workspace of the window. The window itself may be hidden.
pub fn isOnVisible(window: *const windows.Window) bool {
    return isVisible(window.screen_ptr, window.frame.?.workspace);
}

/// The visible one where the window is. It may be on another one itself.
pub fn near(window: *const windows.Window) c_int {
    return workspacesets.ofHead(window.screen_ptr, xinerama.wGetHeadForWindow(window)).current;
}

/// Where windows appear if nothing else is said.
pub fn forNewWindows(screen: *const screens.Screen) c_int {
    return active(screen);
}

/// The one that a clip belongs to.
pub fn ofClip(clip: *const docks.Dock) c_int {
    for (all(clip.screen_ptr), 0..) |workspace, i| if (workspace.clip == clip) return @intCast(i);
    return workspacesets.ofPrimary(clip.screen_ptr).current;
}

/// Whether an icon that is on all workspaces is in both clips: those of one monitor.
pub fn haveSameIcons(a: *const docks.Dock, b: *const docks.Dock) bool {
    const one = at(a.screen_ptr, ofClip(a));
    const other = at(b.screen_ptr, ofClip(b));
    return one.home == other.home or one.set.isShared();
}

/// Null if the clip is on its monitor with this place.
pub fn keepClipInside(screen: *const screens.Screen, set: *const Set, x: c_int, y: c_int) ?struct { x: c_int, y: c_int } {
    const head = xinerama.wGetRectForHead(screen, if (set.isShared()) return null else set.head orelse return null);
    const size = docks.iconSize();
    const new_x = std.math.clamp(x, head.pos.x, @max(head.pos.x, head.pos.x + cast(c_int, head.size.width) - size));
    const new_y = std.math.clamp(y, head.pos.y, @max(head.pos.y, head.pos.y + cast(c_int, head.size.height) - size));
    return if (new_x == x and new_y == y) null else .{ .x = new_x, .y = new_y };
}

// The user counts only those of one set. `beside` is any of them

/// Where it is in its set, beginning with 0.
pub fn positionOf(screen: *const screens.Screen, number: c_int) c_int {
    var position: c_int = 0;
    for (all(screen)[0..@intCast(number)]) |workspace| {
        if (workspace.set == at(screen, number).set) position += 1;
    }
    return position;
}

pub fn countOf(screen: *const screens.Screen, beside: c_int) c_int {
    var count: c_int = 0;
    for (all(screen)) |workspace| {
        if (workspace.set == at(screen, beside).set) count += 1;
    }
    return count;
}

pub fn firstOf(screen: *const screens.Screen, set: *const Set) ?c_int {
    for (all(screen), 0..) |workspace, i| if (workspace.set == set) return @intCast(i);
    return null;
}

/// Null if there are not so many.
pub fn atPosition(screen: *const screens.Screen, beside: c_int, position: c_int) ?c_int {
    if (position < 0) return null;
    var left = position;
    for (all(screen), 0..) |workspace, i| {
        if (workspace.set != at(screen, beside).set) continue;
        if (left == 0) return @intCast(i);
        left -= 1;
    }
    return null;
}

/// Makes those that are missing, if there may be so many.
pub fn makeUpTo(screen: *screens.Screen, beside: c_int, position: c_int) ?c_int {
    while (countOf(screen, beside) <= position) _ = makeIn(screen, at(screen, beside).set) orelse return null;
    return atPosition(screen, beside, position);
}

/// So many after it, or before it if the amount is negative. The settings say what comes
/// after the last one. Null if there is nothing.
pub fn further(screen: *screens.Screen, from: c_int, amount: c_int) ?c_int {
    const count = countOf(screen, from);
    const position = positionOf(screen, from) + amount;
    if (position >= 0 and position < count) return atPosition(screen, from, position);
    if (position >= count and preferences.ws_advance) return makeUpTo(screen, from, position);
    return if (preferences.ws_cycle) around(screen, from, amount) else null;
}

/// The same, but the first one always comes after the last one.
pub fn around(screen: *const screens.Screen, from: c_int, amount: c_int) c_int {
    return atPosition(screen, from, @mod(positionOf(screen, from) + amount, countOf(screen, from))).?;
}

/// They are in layers of ten, because there are ten keys for them.
pub const layer = 10;

/// Which of the keys leads to it from where the user is. Null if it is in another layer.
pub fn keyOf(screen: *const screens.Screen, number: usize) ?c_int {
    const current = active(screen);
    if (current >= screen.workspaceCount() or at(screen, @intCast(number)).set != at(screen, current).set) return null;
    const position = positionOf(screen, @intCast(number));
    return if (@divTrunc(position, layer) == @divTrunc(positionOf(screen, current), layer)) @rem(position, layer) else null;
}

fn hasClips() bool {
    return !preferences.flags.noclip;
}

/// What the notifications about workspaces carry.
/// The caller frees it.
fn defaultName(workspace: c_int) [:0]u8 {
    const format = tr("Workspace %i");
    const buffer = gpa.alloc(u8, std.mem.len(format) + 16) catch common.oom();
    defer gpa.free(buffer);
    _ = c.snprintf(buffer.ptr, buffer.len, format, workspace + 1);
    return copy(std.mem.sliceTo(buffer, 0));
}

fn copy(text: []const u8) [:0]u8 {
    const new = gpa.allocSentinel(u8, text.len, 0) catch common.oom();
    @memcpy(new, text);
    return new;
}

/// As much of a name as we keep. It does not end in the middle of a character.
fn fitting(name: []const u8) []const u8 {
    if (name.len <= longest_name) return name;
    var end: usize = longest_name;
    while (end > longest_name - 3 and name[end] & 0xc0 == 0x80) end -= 1;
    return name[0..end];
}

/// Of a workspace or an entry.
fn replaceText(text: anytype, new: [*:0]const u8) void {
    common.free(text.*);
    text.* = common.copyText(new);
}

/// Room for what label() writes.
pub const longest_label = longest_name + @sizeOf(monitors.Name) + 4;

/// Its name for a menu. With several monitors, with the one that shows it.
pub fn label(screen: *const screens.Screen, number: usize, buffer: *[longest_label]u8) [:0]const u8 {
    const workspace = all(screen)[number];
    const name = fitting(std.mem.span(workspace.name));
    // The monitor to which it goes back is also of interest, as the names can be the same
    const is_guest = workspace.home != workspace.set and !workspace.set.isShared() and !workspace.home.isShared();
    const has_several = workspacesets.areSeveral(screen);
    if (!has_several and !is_guest) return std.fmt.bufPrintSentinel(buffer, "{s}", .{name}, 0) catch unreachable;
    const monitor = if (has_several) workspace.set else workspace.home;
    return std.fmt.bufPrintSentinel(buffer, "{s} ({s})", .{ name, monitor.nameText() }, 0) catch unreachable;
}

// Making and removing them

pub fn wWorkspaceMake(screen: *screens.Screen, count: c_int) void {
    var i: c_int = 0;
    while (i < count) : (i += 1) {
        // A program can ask for any number of them
        _ = wWorkspaceNew(screen) orelse return;
    }
}

/// Where the user is.
pub fn wWorkspaceNew(screen: *screens.Screen) ?c_int {
    return makeIn(screen, screen.active_set.?);
}

/// Returns its number, or null if there are too many.
pub fn makeIn(screen: *screens.Screen, set: *Set) ?c_int {
    const number = screen.workspaceCount();
    if (number >= c.MAX_WORKSPACES) return null;

    var position: c_int = 0;
    for (all(screen)) |other| {
        if (other.set == set) position += 1;
    }
    const workspace = gpa.create(Workspace) catch common.oom();
    workspace.* = .{
        .name = defaultName(position).ptr,
        .clip = if (hasClips()) newClip(screen, set) else null,
        .set = set,
        .home = set,
    };
    screen.workspaces.append(gpa, workspace) catch common.oom();

    wWorkspaceMenuUpdate(screen, screen.workspace_menu);
    wWorkspaceMenuUpdate(screen, screen.clip_ws_menu);
    pagerinfo.tellSize(screen);
    notifications.workspace_created.tell(screen);
    events.wSendRequests();
    return number;
}

/// The clips of a monitor share an icon. It stays with the one that is shown.
fn newClip(screen: *screens.Screen, set: *Set) *docks.Dock {
    const shown = if (set.clip_icon) |icon| icon.dock else null;
    const clip = docks.wDockCreate(screen, .clip, null, set);
    if (shown) |dock| set.clip_icon.?.dock = dock;
    return clip;
}

/// Those behind it get other numbers. Fails if there are windows on it, or if it is the only
/// one of its monitor.
pub fn wWorkspaceDelete(screen: *screens.Screen, number: c_int) bool {
    if (number < 0 or countOf(screen, number) < 2) return false;
    // The user answers a question about an icon, maybe about one in the clip of the workspace
    if (global.program.state == .modal) return false;
    const workspace = at(screen, number);

    var next: ?*windows.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (isOmnipresent(window) or window.frame.?.workspace != number) continue;
        var text: [256]u8 = undefined;
        _ = c.snprintf(&text, text.len, tr("Workspace \"%s\" in use; cannot delete"), workspace.name);
        _ = dialogs.wMessageDialog(screen, tr("Error"), @ptrCast(&text), tr("OK"), null, null);
        return false;
    }

    // The change needs both workspaces
    if (isVisible(screen, number)) {
        wWorkspaceChange(screen, around(screen, number, -1));
        if (isVisible(screen, number)) return false;
        // The change handles events, one may have asked for the same
        if (number >= screen.workspaceCount()) return true;
    }

    if (hasClips()) docks.wDockDestroy(workspace.clip.?);
    common.free(workspace.name);
    if (workspace.map) |map| c.RReleaseImage(map);
    gpa.destroy(workspace);
    _ = screen.workspaces.orderedRemove(@intCast(number));
    renumber(screen, number);
    // They have their backgrounds by their numbers
    backgrounds.show(screen);

    wWorkspaceMenuUpdate(screen, screen.workspace_menu);
    wWorkspaceMenuUpdate(screen, screen.clip_ws_menu);
    // Those that move a window or an icon to a workspace
    for ([_]?*menus.Menu{ screen.workspace_submenu, screen.clip_submenu }) |maybe| {
        const menu = maybe orelse continue;
        shorten(menu, all(screen).len);
        menupaint.wMenuRealize(menu);
    }
    pagerinfo.tellSize(screen);
    notifications.workspace_destroyed.tell(screen);

    return true;
}

/// This one is gone.
fn renumber(screen: *screens.Screen, gone: c_int) void {
    for (screen.workspace_sets.items) |set| {
        if (set.last == gone) set.last = set.current;
        if (set.last > gone) set.last -= 1;
        if (set.current > gone) set.current -= 1;
    }
    savedstates.renumber(gone);
    // Several windows can have the same program
    var done: std.AutoHashMapUnmanaged(*anyopaque, void) = .empty;
    defer done.deinit(gpa);
    var next: ?*windows.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        const frame = window.frame orelse continue;
        if (objects.wApplicationOf(window.main_window)) |application| {
            const known = done.getOrPut(gpa, application) catch common.oom();
            const number = &application.last_workspace;
            if (known.found_existing) {} else if (number.* == gone) number.* = active(screen) else if (number.* > gone) number.* -= 1;
        }
        if (frame.workspace <= gone) continue;
        frame.workspace -= 1;
        notifications.changed_workspace.tell(window);
    }
}

fn shorten(menu: *menus.Menu, count: usize) void {
    while (menu.entries.items.len > count) menus.wMenuRemoveItem(menu, menu.entries.items.len - 1);
}

/// From the configuration: the name, or the number, beginning with 1. The result begins
/// with 0. -1 if there is none with this name.
pub fn wGetWorkspaceNumber(screen: *screens.Screen, text: [*:0]const u8) c_int {
    for (all(screen), 0..) |workspace, i| {
        if (std.mem.orderZ(u8, workspace.name, text) == .eq) return @intCast(i);
    }
    var number: c_int = undefined;
    var length: c_int = 0;
    // A name may only begin with a number
    if (c.sscanf(text, "%i %n", &number, &length) < 1 or text[@intCast(length)] != 0) return -1;
    return number -% 1;
}

/// Without a name it gets the default one.
pub fn wWorkspaceRename(screen: *screens.Screen, number: c_int, text: [*:0]const u8) void {
    if (number >= screen.workspaceCount()) return;
    const trimmed = std.mem.trim(u8, std.mem.span(text), &std.ascii.whitespace);
    const name = if (trimmed.len > 0) copy(fitting(trimmed)) else defaultName(positionOf(screen, number));
    defer gpa.free(name);
    replaceText(&at(screen, number).name, name);

    updateMenus(screen);
    docks.paintClips(screen);
    notifications.workspace_renamed.tell(.{ .screen = screen, .workspace = number });
}

// Changing to another one

/// Makes the workspace if there is none with this number.
pub fn wWorkspaceChange(screen: *screens.Screen, number: c_int) void {
    if (screen.flags.startup or screen.flags.startup2 or screen.flags.ignore_focus_events) return;
    if (!isVisible(screen, number)) wWorkspaceForceChange(screen, number);
}

/// The user has chosen this one, which another monitor may already show.
pub fn goTo(screen: *screens.Screen, number: c_int) void {
    if (number < 0 or number >= screen.workspaceCount() or !isVisible(screen, number)) return wWorkspaceChange(screen, number);
    if (at(screen, number).set == screen.active_set) return;
    workspacesets.setActive(screen, at(screen, number).set);
    focusOne(screen, null);
}

pub fn wWorkspaceRelativeChange(screen: *screens.Screen, amount: c_int) void {
    // A window that is still flying to its place would land in the new workspace
    if (global.ignore_workspace_change) return;
    if (further(screen, active(screen), amount)) |number| wWorkspaceChange(screen, number);
}

/// Also if it is the current one.
pub fn wWorkspaceForceChange(screen: *screens.Screen, number: c_int) void {
    if (number >= c.MAX_WORKSPACES or number < 0) return;
    if (preferences.enable_workspace_pager and !global.process_workspacemap_event) {
        const set = if (number < screen.workspaceCount()) at(screen, number).set else screen.active_set.?;
        workspacemap.wWorkspaceMapUpdate(screen, set);
    }
    wWorkspaceMake(screen, number - screen.workspaceCount() + 1);
    const set = at(screen, number).set;
    docks.wClipUpdateForWorkspaceChange(screen, number);
    screen.active_set = set;
    set.last = set.current;
    set.current = number;
    backgrounds.show(screen);
    wWorkspaceMenuUpdate(screen, screen.workspace_menu);
    wWorkspaceMenuUpdate(screen, screen.clip_ws_menu);

    if (screen.focused_window != null) {
        const wanted = showWindows(screen, number);
        // Windows that come and go cause events that would change the focus. That flickers
        screen.flags.ignore_focus_events = true;
        events.wHandlePendingEvents();
        screen.flags.ignore_focus_events = false;
        focusOne(screen, wanted);
    }

    // The icons of several workspaces could lie on top of each other
    if (!preferences.sticky_icons) arrange.wArrangeIcons(screen, false);
    if (screen.dock) |dock| iconpaint.wIconPaint(docks.mainIcon(dock).icon);
    const clip = at(screen, number).clip;
    if (hasClips() and (clip.?.auto_collapse or clip.?.auto_raise_lower)) {
        // Then it notices if the pointer is on it
        cores.wCoreUnmap(set.clip_icon.?.icon.core);
        cores.wCoreMap(set.clip_icon.?.icon.core);
    } else if (set.clip_icon) |icon| {
        iconpaint.wIconPaint(icon.icon);
    }
    screens.wScreenUpdateUsableArea(screen);
    pagerinfo.tellSize(screen);
    workspacename.wWorkspaceNameShow(screen, number);
    notifications.workspace_changed.tell(screen);
}

/// The monitors or the settings have changed.
pub fn updateSets(screen: *screens.Screen) void {
    if (workspacesets.update(screen)) {
        for (screen.workspace_sets.items) |set| {
            if (set.head == null or screen.focused_window == null) continue;
            _ = showWindows(screen, set.current);
        }
        if (screen.focused_window) |window| if (window.flags.focused and !isOnVisible(window) and !isOmnipresent(window)) focusOne(screen, null);
    }
    // Its monitor may have come back
    if (screen.focused_window) |window| if (window.flags.focused and isOnVisible(window) and !isOmnipresent(window)) {
        screen.active_set = at(screen, window.frame.?.workspace).set;
    };
    backgrounds.show(screen);
    docks.arrangeClips(screen);
    updateMenus(screen);
    // Other menus have the name of the monitor, too
    if (screen.workspace_sets.items.len > 1) for (0..all(screen).len) |i| {
        notifications.workspace_renamed.tell(.{ .screen = screen, .workspace = @intCast(i) });
    };
    pagerinfo.tellSize(screen);
    notifications.workspace_changed.tell(screen);
}

/// At the start, on every monitor.
pub fn showFirst(screen: *screens.Screen) void {
    const start = screen.active_set.?;
    for (screen.workspace_sets.items) |set| {
        if (set.head == null or set == start) continue;
        wWorkspaceForceChange(screen, firstOf(screen, set) orelse continue);
        set.last = set.current;
    }
    // This one has the user in the end
    start.last = firstOf(screen, start).?;
    wWorkspaceForceChange(screen, start.last);
}

/// Those that were visible before a restart.
pub fn showLast(screen: *screens.Screen) void {
    if (!workspacesets.areSeveral(screen)) return;
    const states = (plist.sessionOf(screen) orelse return).get(list_key) orelse return;
    for (states.items() orelse return, 0..) |state, i| {
        if (i < all(screen).len and plist.isTrue(state.get(visible_key))) wWorkspaceForceChange(screen, @intCast(i));
    }
}

pub fn updateMenus(screen: *screens.Screen) void {
    wWorkspaceMenuUpdate(screen, screen.workspace_menu);
    wWorkspaceMenuUpdate(screen, screen.clip_ws_menu);
}

fn isShown(window: *const windows.Window) bool {
    return window.flags.mapped or window.flags.shaded;
}

fn canHaveFocus(window: *const windows.Window) bool {
    return !common.hasAttribute(window, "no_focusable");
}

/// Shows the windows of the workspace, then hides those of the others of the same monitor. Returns the one that
/// should have the focus.
fn showWindows(screen: *screens.Screen, number: c_int) ?*windows.Window {
    var hidden: std.ArrayList(*windows.Window) = .empty;
    defer hidden.deinit(gpa);
    var wanted: ?*windows.Window = null;
    var omnipresent: ?*windows.Window = null;

    const set = at(screen, number).set;
    const focused: *windows.Window = screen.focused_window.?;
    if (at(screen, focused.frame.?.workspace).set != set) {
        // The user goes to the other monitor
    } else if ((isOmnipresent(focused) and isShown(focused) and canHaveFocus(focused)) or focused.flags.changing_workspace) wanted = focused;

    var next: ?*windows.Window = focused;
    while (next) |window| : (next = window.prev) {
        if (at(screen, window.frame.?.workspace).set != set) continue;
        if (window.flags.selected) {
            // They come along
            windowplace.wWindowChangeWorkspace(window, number);
            if (!window.flags.miniaturized and wanted == null) wanted = window;
        } else if (window.frame.?.workspace == number) {
            if (window.flags.hidden) continue;
            if (!window.flags.mapped and !window.flags.miniaturized) {
                workspacesets.followWorkspace(window);
                windowplace.wWindowMap(window);
                if (wanted == null and canHaveFocus(window)) wanted = window;
            }
            if (ownMiniwindow(window)) |icon| {
                icon.mapped = true;
                cores.wCoreMap(icon.core);
            }
        } else if (isOmnipresent(window)) {
            window.frame.?.workspace = @intCast(number);
            if (objects.wApplicationOf(window.main_window)) |application| application.last_workspace = number;
            if (omnipresent == null and isShown(window)) omnipresent = window;
        } else {
            if (isShown(window) and !window.flags.changing_workspace) hidden.append(gpa, window) catch common.oom();
            if (ownMiniwindow(window)) |icon| {
                cores.wCoreUnmap(icon.core);
                icon.mapped = false;
            }
        }
    }
    while (hidden.pop()) |window| windowplace.wWindowUnmap(window);
    return wanted orelse omnipresent;
}

/// The miniwindow, if it is only on the workspace of its window.
fn ownMiniwindow(window: *windows.Window) ?*icons.Icon {
    if (preferences.sticky_icons or !window.flags.miniaturized or isOmnipresent(window)) return null;
    return window.icon;
}

fn focusOne(screen: *screens.Screen, maybe: ?*windows.Window) void {
    var wanted = maybe;
    // Its program may have closed it when we hid another one
    if (wanted != null) {
        var next: ?*windows.Window = screen.focused_window;
        while (next) |window| : (next = window.prev) {
            if (window == wanted) break;
        } else wanted = null;
    }
    // All windows may be gone by now
    if (screen.focused_window) |window| {
        if (wanted == null and window.flags.mapped and at(screen, window.frame.?.workspace).set == screen.active_set) wanted = window;
        // The last one can be on another monitor
        var next: ?*windows.Window = if (screen.workspace_sets.items.len > 1) window else null;
        while (next) |other| : (next = other.prev) {
            if (wanted != null) break;
            if (other.flags.mapped and canHaveFocus(other) and at(screen, other.frame.?.workspace).set == screen.active_set) wanted = other;
        }
    }
    if (preferences.focus_mode == .click) return focus.wSetFocusTo(screen, wanted);

    var below: c.Window = undefined;
    const under_pointer: ?*windows.Window = if (input.wQueryPointer(screen, &below, null, null, null)) windows.wWindowFor(below) else null;
    const use_wanted = under_pointer == null and preferences.focus_mode == .sloppy;
    focus.wSetFocusTo(screen, if (use_wanted) wanted else under_pointer);
}

// Their menus. One is a submenu of the root menu, the other one belongs to the clip

fn entryFor(menu: *menus.Menu, workspace: usize) *menus.Entry {
    return menu.entries.items[first_in_menu + workspace];
}

fn screenOf(menu: *menus.Menu) *screens.Screen {
    return menu.frame.screen_ptr;
}

fn numberOf(entry: *menus.Entry) c_int {
    return @intCast(@intFromPtr(entry.clientdata));
}

fn workspaceChosen(menu: *menus.Menu, entry: *menus.Entry) void {
    goTo(screenOf(menu), numberOf(entry));
}

fn newChosen(menu: *menus.Menu, _: *menus.Entry) void {
    const screen = screenOf(menu);
    if (wWorkspaceNew(screen)) |number| wWorkspaceChange(screen, number);
}

fn destroyLastChosen(menu: *menus.Menu, _: *menus.Entry) void {
    const screen = screenOf(menu);
    _ = wWorkspaceDelete(screen, lastOf(screen));
}

/// The one at the end where the user is.
fn lastOf(screen: *const screens.Screen) c_int {
    return around(screen, active(screen), countOf(screen, active(screen)) - 1 - positionOf(screen, active(screen)));
}

fn lastUsedChosen(menu: *menus.Menu, _: *menus.Entry) void {
    const screen = screenOf(menu);
    wWorkspaceChange(screen, last(screen));
}

/// wWorkspaceMenuUpdate() adds the workspaces.
pub fn wWorkspaceMenuMake(screen: *screens.Screen, titled: bool) *menus.Menu {
    const menu = menus.wMenuCreate(screen, if (titled) tr("Workspaces") else null, false);
    _ = menus.wMenuInsertCallback(menu, null, tr("New"), newChosen, null);
    _ = menus.wMenuInsertCallback(menu, null, tr("Destroy Last"), destroyLastChosen, null);
    const last_used = menus.wMenuInsertCallback(menu, null, tr("Last Used"), lastUsedChosen, null);
    last_used.*.rtext = shortcuts.showKey(keybindings.bindings[keybindings.last_workspace]);
    return menu;
}

/// After workspaces have come or gone, or the current one is another.
pub fn wWorkspaceMenuUpdate(screen: *screens.Screen, maybe: ?*menus.Menu) void {
    const menu = maybe orelse return;
    const current = active(screen);
    var buffer: [longest_label]u8 = undefined;
    shorten(menu, first_in_menu + all(screen).len);
    for (0..all(screen).len) |i| {
        if (first_in_menu + i < menu.entries.items.len) continue;
        const entry = menus.wMenuInsertCallback(menu, null, label(screen, i, &buffer), workspaceChosen, @ptrFromInt(i));
        entry.flags.indicator = true;
        entry.flags.indicator_type = .diamond;
        entry.flags.editable = true;
    }
    for (0..all(screen).len) |i| {
        const entry = entryFor(menu, i);
        // Another one may have this number now
        const title = label(screen, i, &buffer);
        if (std.mem.orderZ(u8, entry.text, title) != .eq) replaceText(&entry.text, title);
        if (entry.rtext) |old| common.free(old);
        // The keys are for the ten workspaces around the current one
        entry.rtext = if (keyOf(screen, i)) |key| shortcuts.showKey(keybindings.bindings[@intCast(keybindings.workspace1 + key)]) else null;
        entry.flags.indicator_on = isVisible(screen, @intCast(i));
    }
    menupaint.wMenuRealize(menu);

    enable(menu, .destroy_last, current != lastOf(screen));
    enable(menu, .last_used, last(screen) != current);
    common.keepMenuReachable(menu);
    menupaint.wMenuPaint(menu);
}

fn enable(menu: *menus.Menu, command: Command, yes: bool) void {
    menus.wMenuSetEnabled(menu, @backingInt(command), yes);
}

// Their state in the session

const list_key = "Workspaces";
const name_key = "Name";
const clip_key = "Clip";
/// Only with several monitors.
const monitor_key = "Monitor";
const visible_key = "Visible";

/// Without the clip its old state is kept.
pub fn saveState(screen: *screens.Screen, old_state: *const PropList) void {
    const old_list = old_state.get(list_key);
    const old: []const *PropList = if (old_list) |old_workspaces| old_workspaces.items() orelse &.{} else &.{};
    const list = plist.newArray();
    for (all(screen), 0..) |workspace, i| {
        const state = plist.newDictionary();
        plist.putText(state, name_key, workspace.name);
        if (screen.workspace_sets.items.len > 1) plist.putText(state, monitor_key, workspace.home.nameText());
        if (workspacesets.areSeveral(screen)) plist.putBool(state, visible_key, isVisible(screen, @intCast(i)));
        if (hasClips()) {
            plist.put(state, clip_key, dockstate.describeClip(workspace));
        } else if (i < old.len) {
            if (old[i].get(clip_key)) |clip| state.set(clip_key, clip);
        }
        list.add(state);
    }
    plist.put(plist.sessionOf(screen).?, list_key, list);
}

pub fn wWorkspaceRestoreState(screen: *screens.Screen) void {
    const list = (plist.sessionOf(screen) orelse return).get(list_key) orelse return;
    const states = list.items() orelse return;
    for (states[0..@min(states.len, c.MAX_WORKSPACES)], 0..) |state, i| {
        if (i >= screen.workspaceCount()) _ = wWorkspaceNew(screen);
        const workspace = all(screen)[i];
        if (plist.getText(state, monitor_key)) |monitor| {
            workspace.home = if (monitor.len > 0) workspacesets.named(screen, monitor) else workspacesets.ofPrimary(screen);
        } else workspace.home = workspacesets.ofPrimary(screen);
        // Old versions wrote only the name
        const name = state.text() orelse plist.getText(state, name_key);
        if (name) |text| replaceText(&workspace.name, text);
        notifications.workspace_renamed.tell(.{ .screen = screen, .workspace = @intCast(i) });
    }
    // They may belong to other monitors now
    _ = workspacesets.update(screen);
    if (hasClips()) {
        for (states[0..@min(states.len, all(screen).len)], 0..) |state, i| restoreClip(screen, i, state.get(clip_key));
        docks.arrangeClips(screen);
    }
    updateMenus(screen);
}

fn restoreClip(screen: *screens.Screen, number: usize, state: ?*const PropList) void {
    const workspace = all(screen)[number];
    if (workspace.clip) |old| docks.wDockDestroy(old);
    const clip: *docks.Dock = dockstate.restoreDock(screen, state, .clip, workspace.set);
    workspace.clip = clip;
    if (number != workspace.set.current) docks.wDockHideIcons(clip);

    // restoreDock() only marks the icons that are on all workspaces, because the clip
    // was not in its place yet. The first workspace of the monitor has them until another
    // one is shown
    const first = for (all(screen)) |other| {
        if (haveSameIcons(other.clip.?, clip)) break other.clip.?;
    } else unreachable;
    var moved: c_int = 0;
    for (docks.iconsOf(clip)) |*place| {
        const icon = place.* orelse continue;
        if (!icon.omnipresent) continue;
        icon.omnipresent = false;
        if (docks.wClipMakeIconOmnipresent(icon, true) != .success or clip == first) continue;
        place.* = null;
        clip.icon_count -= 1;
        moved += 1;
        const free = for (docks.iconsOf(first)) |*other| {
            if (other.* == null) break other;
        } else unreachable; // They all have different places
        free.* = icon;
        icon.dock = first;
    }
    first.icon_count += moved;
}
