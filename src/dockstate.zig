//! The dock, the clips and the drawers in the state that is saved when we end.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const names = @import("names.zig");
const plist = @import("plist.zig");
const dock_file = @import("dock.zig");
const drawers = @import("drawers.zig");
const mouse = @import("dockmouse.zig");
const slots = @import("dockslots.zig");
const stacking = @import("stacking.zig");
const appicons = @import("appicon.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const workspaces = @import("workspace.zig");
const workspacesets = @import("workspacesets.zig");
const c = common.c;
const cast = common.cast;
const tr = common.tr;
const getText = plist.getText;
const newDictionary = plist.newDictionary;
const putBool = plist.putBool;
const putText = plist.putText;

const AppIcon = dock_file.AppIcon;
const Dock = dock_file.Dock;
const PropList = @import("base").proplist.PropList;
const Screen = dock_file.Screen;
const coreOf = dock_file.coreOf;
const has_drops = dock_file.has_drops;
const iconSize = dock_file.iconSize;
const iconsOf = dock_file.iconsOf;
const mainIcon = dock_file.mainIcon;
const position = dock_file.position;

const applications = "Applications";
const clips = "Clips";

/// What is in the state for "yes".
fn isYes(text: []const u8) bool {
    return std.ascii.eqlIgnoreCase(text, "YES");
}

// Saving

fn putPosition(dictionary: *PropList, x: c_int, y: c_int) void {
    var buffer: [32]u8 = undefined;
    putText(dictionary, "Position", std.fmt.bufPrintSentinel(&buffer, "{d},{d}", .{ x, y }, 0) catch unreachable);
}

fn putCommands(dictionary: *PropList, icon: *const AppIcon) void {
    if (has_drops) putText(dictionary, "DropCommand", icon.dnd_command);
    putText(dictionary, "PasteCommand", icon.paste_command);
}

fn describeIcon(icon: *AppIcon) *PropList {
    const screen = dock_file.screenOf(icon);
    const state = newDictionary();
    putText(state, "Command", if (icon.command != null) icon.command else "-");
    const name = names.EscapeWM_CLASS(icon.wm_instance, icon.wm_class);
    defer common.free(name);
    putText(state, "Name", name);
    putBool(state, "AutoLaunch", icon.auto_launch);
    putBool(state, "Lock", icon.lock);
    putBool(state, "Forced", icon.forced_dock);
    putBool(state, "BuggyApplication", icon.buggy_app);
    const is_clip = dock_file.isMainClipIcon(icon) and !preferences.flags.clip_merged_in_dock;
    if (is_clip) putPosition(state, icon.x_pos, icon.y_pos) else putPosition(state, icon.xindex, icon.yindex);
    const is_main = icon.xindex == 0 and icon.yindex == 0;
    if (icon.dock != screen.dock and !is_main) putBool(state, "Omnipresent", icon.omnipresent);
    putCommands(state, icon);
    return state;
}

fn describe(dock: *Dock) *PropList {
    const list = plist.newArray();
    const icons = if (dock.type == .dock) iconsOf(dock) else dock_file.programsOf(dock);
    for (icons) |maybe| if (maybe) |icon| if (!icon.attracted) list.add(describeIcon(icon));

    const state = newDictionary();
    plist.put(state, applications, list);
    if (dock.type == .dock) {
        // Each height of the screen has its own
        var buffer: [64]u8 = undefined;
        plist.put(state, nameForHeight(&buffer, dock.screen_ptr), list.retain());
        putPosition(state, dock.x_pos, dock.y_pos);
    } else {
        putBool(state, "Collapsed", dock.collapsed);
        putBool(state, "AutoCollapse", dock.auto_collapse);
        putBool(state, "AutoAttractIcons", dock.attract_icons);
    }
    if (dock.type != .drawer) {
        putBool(state, "Lowered", dock.lowered);
        putBool(state, "AutoRaiseLower", dock.auto_raise_lower);
    }
    return state;
}

fn nameForHeight(buffer: []u8, screen: *const Screen) [:0]u8 {
    return std.fmt.bufPrintSentinel(buffer, applications ++ "{d}", .{screen.scr_height}, 0) catch unreachable;
}

/// Keeps the icons for other heights of the screen, which are in the state from before.
pub fn saveDock(screen: *Screen, maybe_old: ?*const PropList) void {
    const state = describe(screen.dock.?);
    if (maybe_old) |old| if (old.value == .dictionary) for (old.value.dictionary.keys(), old.value.dictionary.values()) |key, value| {
        const name = key.text() orelse continue;
        if (!std.ascii.startsWithIgnoreCase(name, applications) or state.get(name) != null) continue;
        state.set(name, value);
    };
    plist.put(plist.sessionOf(screen).?, "Dock", state);
}

/// The main icons.
pub fn wClipSaveState(screen: *Screen, old: *const PropList) void {
    const session = plist.sessionOf(screen).?;
    plist.put(session, "Clip", describeIcon(workspacesets.ofPrimary(screen).clip_icon.?));

    // Those of the monitors, from the corner of each
    if (screen.workspace_sets.items.len < 2) return keepClips(session, old);
    const list = newDictionary();
    for (screen.workspace_sets.items) |set| {
        const icon = set.clip_icon orelse continue;
        if (set.isShared()) continue;
        const state = describeIcon(icon);
        putPosition(state, icon.x_pos - cast(c_int, set.rect.x), icon.y_pos - cast(c_int, set.rect.y));
        plist.put(list, set.nameText(), state);
    }
    plist.put(session, clips, list);
    // And of monitors that were not there
    const before = old.get(clips) orelse return;
    if (before.value == .dictionary) for (before.value.dictionary.keys(), before.value.dictionary.values()) |key, value| {
        const name = key.text() orelse continue;
        if (list.get(name) == null) list.set(name, value);
    };
}

pub fn keepClips(session: *PropList, old: *const PropList) void {
    if (old.get(clips)) |states| session.set(clips, states);
}

pub fn describeClip(workspace: *const workspaces.Workspace) *PropList {
    return describe(workspace.clip.?);
}

pub fn wDrawersSaveState(screen: *Screen) void {
    const list = plist.newArray();
    for (screen.drawers.items) |drawer| {
        const main = mainIcon(drawer);
        const state = newDictionary();
        putText(state, "Name", main.wm_instance);
        putPosition(state, main.x_pos, main.y_pos);
        putCommands(state, main);
        plist.put(state, "Dock", describe(drawer));
        list.add(state);
    }
    plist.put(plist.sessionOf(screen).?, "Drawers", list);
}

// Restoring

fn complain(name: [*:0]const u8) void {
    common.warning(@src(), tr("bad value in dock state info:%s"), .{name});
}

fn complainAboutIcon(name: [*:0]const u8) void {
    common.warning(@src(), tr("bad value in docked icon state info %s"), .{name});
}

/// Keeps what is there if it is missing.
fn restoreCommands(icon: *AppIcon, state: *const PropList) void {
    if (has_drops) if (getText(state, "DropCommand")) |command| {
        icon.dnd_command = common.copyText(command);
    };
    if (getText(state, "PasteCommand")) |command| icon.paste_command = common.copyText(command);
}

fn iconFlag(state: *const PropList, name: [:0]const u8) bool {
    const value = state.get(name) orelse return false;
    if (value.text()) |text| return isYes(text);
    complainAboutIcon(name);
    return false;
}

fn dockFlag(state: *const PropList, name: [:0]const u8) bool {
    const value = state.get(name) orelse return false;
    if (value.text()) |text| return isYes(text);
    complain(name);
    return false;
}

/// It has the row `index` if its place is unknown.
fn restoreIcon(screen: *Screen, state: *const PropList, kind: dock_file.Kind, index: c_int) ?*AppIcon {
    const command = getText(state, "Command") orelse return null;
    const name = names.parseWindowName(state.get("Name") orelse return null, "dock");
    defer name.free();
    if (name.isEmpty()) return null;
    if (std.mem.eql(u8, command, "-")) return null;

    const icon: *AppIcon = appicons.wAppIconCreateForDock(screen, command, name.instance, name.class, .normal);
    mouse.listen(icon);
    restoreCommands(icon, state);
    icon.auto_launch = iconFlag(state, "AutoLaunch");
    icon.lock = iconFlag(state, "Lock");
    icon.forced_dock = iconFlag(state, "Forced");
    icon.buggy_app = iconFlag(state, "BuggyApplication");
    if (getText(state, "Position")) |text| {
        if (c.sscanf(text.ptr, "%hi,%hi", &icon.xindex, &icon.yindex) != 2) complainAboutIcon("Position");
        if (kind == .dock) icon.xindex = 0;
    } else {
        icon.yindex = @truncate(index);
        icon.xindex = 0;
    }
    const omnipresent = kind == .clip and iconFlag(state, "Omnipresent");
    icon.omnipresent = omnipresent;
    icon.running = false;
    icon.docked = true;
    return icon;
}

/// Adds it as the last one.
fn show(dock: *Dock, icon: *AppIcon) void {
    icon.dock = dock;
    icon.x_pos = position(dock.x_pos, icon.xindex);
    icon.y_pos = position(dock.y_pos, icon.yindex);
    dock_file.useLevel(dock, icon);
    cores.wCoreConfigure(coreOf(icon), icon.x_pos, icon.y_pos, 0, 0);
    if (!dock.collapsed) cores.wCoreMap(coreOf(icon));
    stacking.wRaiseFrame(coreOf(icon));
    dock.icon_count += 1;
}

/// The main icon, which is the same for all clips of a monitor.
pub fn clipIconOf(screen: *Screen, set: *workspacesets.Set) *AppIcon {
    if (set.clip_icon) |icon| return icon;
    const icon = dock_file.createMainIcon(screen, .clip, null);
    set.clip_icon = icon;
    icon.x_pos = cast(c_int, set.rect.x);
    icon.y_pos = cast(c_int, set.rect.y);
    if (plist.sessionOf(screen) != null) restoreClipIcon(screen, set);
    return icon;
}

/// The state was not known when they were made.
pub fn restoreClipIcons(screen: *Screen) void {
    for (screen.workspace_sets.items) |set| if (set.clip_icon != null) restoreClipIcon(screen, set);
}

fn restoreClipIcon(screen: *Screen, set: *const workspacesets.Set) void {
    const icon = set.clip_icon.?;
    const session = plist.sessionOf(screen).?;
    const list = if (set.isShared()) null else session.get(clips);
    const own = if (list) |states| states.get(set.nameText()) else null;
    // Old versions know only one, and so do we with one monitor
    const state = own orelse if (set == workspacesets.ofPrimary(screen)) session.get("Clip") orelse return else return;
    if (state.get("Position")) |value| {
        if (value.text()) |text| {
            if (c.sscanf(text.ptr, "%i,%i", &icon.x_pos, &icon.y_pos) != 2) complain("Position");
            if (own != null) {
                icon.x_pos +%= cast(c_int, set.rect.x);
                icon.y_pos +%= cast(c_int, set.rect.y);
            }
            keepOnScreen(screen, &icon.x_pos, &icon.y_pos);
            if (workspaces.keepClipInside(screen, set, icon.x_pos, icon.y_pos)) |inside| {
                icon.x_pos = inside.x;
                icon.y_pos = inside.y;
            }
        } else complain("Position");
    }
    restoreCommands(icon, state);
}

fn keepOnScreen(screen: *Screen, x: *c_int, y: *c_int) void {
    if (!slots.isOnScreen(screen, x.*, y.*)) _ = screens.wScreenKeepInside(screen, x, y, iconSize(), iconSize());
}

/// For the dock and for a clip.
pub fn restoreDock(screen: *Screen, maybe: ?*const PropList, kind: dock_file.Kind, set: ?*workspacesets.Set) *Dock {
    const dock = dock_file.wDockCreate(screen, kind, null, set);
    const state = maybe orelse return dock;
    if (state.get("Position")) |value| {
        if (value.text()) |text| {
            if (c.sscanf(text.ptr, "%i,%i", &dock.x_pos, &dock.y_pos) != 2) complain("Position");
            var x = dock.x_pos;
            keepOnScreen(screen, &x, &dock.y_pos);
            if (kind == .clip) {
                dock.x_pos = std.math.clamp(dock.x_pos, 0, @max(0, screen.scr_width - iconSize()));
            } else goToSide(dock);
        } else complain("Position");
    }
    dock.lowered = dockFlag(state, "Lowered");
    dock.collapsed = dockFlag(state, "Collapsed");
    if (dockFlag(state, "AutoCollapse")) {
        dock.auto_collapse = true;
        dock.collapsed = true;
    }
    if (dockFlag(state, "AutoRaiseLower")) dock.auto_raise_lower = true;
    dock.attract_icons = dockFlag(state, "AutoAttractIcons");
    restorePrograms(dock, state);
    return dock;
}

/// To the closer one.
fn goToSide(dock: *Dock) void {
    const left = dock_file.xOnSide(dock.screen_ptr, false);
    const right = dock_file.xOnSide(dock.screen_ptr, true);
    dock.on_right_side = dock.x_pos >= @divTrunc(left + right, 2);
    dock.x_pos = if (dock.on_right_side) right else left;
}

fn restorePrograms(dock: *Dock, state: *const PropList) void {
    const screen: *Screen = dock.screen_ptr;
    var buffer: [64]u8 = undefined;
    const list = state.get(nameForHeight(&buffer, screen)) orelse state.get(applications) orelse return;
    const states = list.items() orelse return;
    if (states.len == 0) return;

    // The first one of the dock is its main icon, which can also be a program
    const default = mainIcon(dock);
    const is_dock = dock.type == .dock;
    if (is_dock) dock.icon_count = 0;
    for (states) |its_state| {
        if (dock.icon_count >= dock.maxIcons()) {
            common.warning(@src(), tr("there are too many icons stored in dock. Ignoring what doesn't fit"), .{});
            break;
        }
        const icon = restoreIcon(screen, its_state, dock.type, dock.icon_count);
        dock.icon_array[@intCast(dock.icon_count)] = icon;
        if (icon) |known| show(dock, known) else if (is_dock and dock.icon_count == 0) dock.icon_count = 1;
    }

    if (dock.icon_array[0] == null) {
        default.x_pos = dock.x_pos;
        default.y_pos = dock.y_pos;
        dock_file.useLevel(dock, default);
        dock.icon_array[0] = default;
        cores.wCoreMove(coreOf(default), dock.x_pos, dock.y_pos);
    } else if (mainIcon(dock) != default) {
        appicons.wAppIconDestroy(default);
    }
}

pub fn wDrawersRestoreState(screen: *Screen) void {
    const session = plist.sessionOf(screen) orelse return;
    const list = session.get("Drawers") orelse return;
    for (list.items() orelse return) |state| if (state.value == .dictionary) restoreDrawer(screen, state);
}

fn restoreDrawer(screen: *Screen, state: *const PropList) void {
    const dock: *const Dock = screen.dock.?;
    const drawer = dock_file.wDockCreate(screen, .drawer, if (getText(state, "Name")) |name| name.ptr else null, null);
    const main = mainIcon(drawer);
    restoreCommands(main, state);
    if (getText(state, "Position")) |text| {
        var x: c_int = 0;
        var y: c_int = 0;
        if (c.sscanf(text.ptr, "%i,%i", &x, &y) != 2) complain("Position");
        // The screen may have been bigger before
        const row = @min(@divTrunc(y -% dock.y_pos, iconSize()), dock.maxIcons() - 1);
        dock_file.move(drawer, dock.x_pos, position(dock.y_pos, row));
    } else complain("Position");

    // It follows the dock, no matter what
    drawer.lowered = dock.lowered;
    dock_file.useLevel(drawer, main);
    stacking.wRaiseFrame(coreOf(main));

    const its_dock = state.get("Dock") orelse return;
    drawer.auto_collapse = drawerFlag(its_dock, "AutoCollapse");
    drawer.collapsed = drawer.auto_collapse or drawerFlag(its_dock, "Collapsed");
    drawer.auto_raise_lower = dock.auto_raise_lower;
    drawer.attract_icons = drawerFlag(its_dock, "AutoAttractIcons");
    if (drawer.attract_icons) screen.attracting_drawer = drawer;

    const list = its_dock.get(applications) orelse return;
    for (list.items() orelse return) |its_state| {
        if (drawer.icon_count >= drawer.maxIcons()) {
            common.warning(@src(), tr("there are too many icons stored in drawer. Ignoring what doesn't fit"), .{});
            break;
        }
        const icon = restoreIcon(screen, its_state, .drawer, drawer.icon_count) orelse continue;
        drawer.icon_array[@intCast(drawer.icon_count)] = icon;
        // The dock may be on the other side now
        drawers.useSide(drawer, icon);
        show(drawer, icon);
    }
    drawers.number(drawer);
}

fn drawerFlag(state: *const PropList, name: [:0]const u8) bool {
    return isYes(getText(state, name) orelse return false);
}
