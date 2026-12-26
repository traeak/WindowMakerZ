//! The dock, the clips and the drawers in the state that is saved when we end.

const std = @import("std");
const common = @import("common.zig");
const plist = @import("plist.zig");
const dock_file = @import("dock.zig");
const drawers = @import("drawers.zig");
const mouse = @import("dockmouse.zig");
const slots = @import("dockslots.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const get = plist.get;
const textOf = plist.textOf;

const AppIcon = dock_file.AppIcon;
const Dock = dock_file.Dock;
const PropList = c.WMPropList;
const Screen = dock_file.Screen;
const coreOf = dock_file.coreOf;
const has_drops = dock_file.has_drops;
const iconSize = dock_file.iconSize;
const iconsOf = dock_file.iconsOf;
const mainIcon = dock_file.mainIcon;
const position = dock_file.position;

const applications = "Applications";

/// What is in the state for "yes".
fn isYes(text: [*:0]const u8) bool {
    return std.ascii.eqlIgnoreCase(std.mem.span(text), "YES");
}

// Saving

fn newDictionary() *PropList {
    return c.WMCreatePLDictionary(null, null).?;
}

fn putText(dictionary: *PropList, name: [*:0]const u8, text: [*c]const u8) void {
    plist.put(dictionary, name, c.WMCreatePLString(text));
}

fn putBool(dictionary: *PropList, name: [*:0]const u8, yes: bool) void {
    putText(dictionary, name, if (yes) "Yes" else "No");
}

fn putPosition(dictionary: *PropList, x: c_int, y: c_int) void {
    var buffer: [32]u8 = undefined;
    putText(dictionary, "Position", std.fmt.bufPrintSentinel(&buffer, "{d},{d}", .{ x, y }, 0) catch unreachable);
}

fn putCommands(dictionary: *PropList, icon: *const AppIcon) void {
    if (has_drops and icon.dnd_command != null) putText(dictionary, "DropCommand", icon.dnd_command);
    if (icon.paste_command != null) putText(dictionary, "PasteCommand", icon.paste_command);
}

fn describeIcon(icon: *AppIcon) *PropList {
    const screen = dock_file.screenOf(icon);
    const state = newDictionary();
    putText(state, "Command", if (icon.command != null) icon.command else "-");
    const name = c.EscapeWM_CLASS(icon.wm_instance, icon.wm_class);
    defer c.wfree(name);
    putText(state, "Name", name);
    putBool(state, "AutoLaunch", icon.auto_launch);
    putBool(state, "Lock", icon.lock);
    putBool(state, "Forced", icon.forced_dock);
    putBool(state, "BuggyApplication", icon.buggy_app);
    const is_clip = dock_file.isMainClipIcon(icon) and !c.wPreferences.flags.clip_merged_in_dock;
    if (is_clip) putPosition(state, icon.x_pos, icon.y_pos) else putPosition(state, icon.xindex, icon.yindex);
    const is_main = icon.xindex == 0 and icon.yindex == 0;
    if (icon.dock != screen.dock and !is_main) putBool(state, "Omnipresent", icon.omnipresent);
    putCommands(state, icon);
    return state;
}

fn describe(dock: *Dock) *PropList {
    const list = c.WMCreatePLArray(null);
    const icons = if (dock.type == c.WM_DOCK) iconsOf(dock) else dock_file.programsOf(dock);
    for (icons) |maybe| if (maybe) |icon| if (!icon.attracted) {
        const state = describeIcon(icon);
        c.WMAddToPLArray(list, state);
        c.WMReleasePropList(state);
    };

    const state = newDictionary();
    plist.put(state, applications, list);
    if (dock.type == c.WM_DOCK) {
        // Each height of the screen has its own
        var buffer: [64]u8 = undefined;
        plist.put(state, nameForHeight(&buffer, dock.screen_ptr), c.WMRetainPropList(list));
        putPosition(state, dock.x_pos, dock.y_pos);
    } else {
        putBool(state, "Collapsed", dock.collapsed);
        putBool(state, "AutoCollapse", dock.auto_collapse);
        putBool(state, "AutoAttractIcons", dock.attract_icons);
    }
    if (dock.type != c.WM_DRAWER) {
        putBool(state, "Lowered", dock.lowered);
        putBool(state, "AutoRaiseLower", dock.auto_raise_lower);
    }
    return state;
}

fn nameForHeight(buffer: []u8, screen: *const Screen) [:0]u8 {
    return std.fmt.bufPrintSentinel(buffer, applications ++ "{d}", .{screen.scr_height}, 0) catch unreachable;
}

/// Keeps the icons for other heights of the screen.
export fn wDockSaveState(screen: *Screen, maybe_old: ?*PropList) void {
    const state = describe(screen.dock);
    if (maybe_old) |old| if (@as(?*PropList, c.WMGetPLDictionaryKeys(old))) |keys| {
        defer c.WMReleasePropList(keys);
        for (0..@intCast(c.WMGetPropListItemCount(keys))) |i| {
            const key = c.WMGetFromPLArray(keys, @intCast(i));
            const name = std.mem.span(textOf(key) orelse continue);
            if (!std.ascii.startsWithIgnoreCase(name, applications) or c.WMGetFromPLDictionary(state, key) != null) continue;
            c.WMPutInPLDictionary(state, key, c.WMGetFromPLDictionary(old, key));
        }
    };
    plist.put(screen.session_state.?, "Dock", state);
}

/// The main icon.
export fn wClipSaveState(screen: *Screen) void {
    plist.put(screen.session_state.?, "Clip", describeIcon(screen.clip_icon));
}

export fn wClipSaveWorkspaceState(screen: *Screen, workspace: c_int) *PropList {
    return describe(screen.workspaces[@intCast(workspace)].*.clip);
}

export fn wDrawersSaveState(screen: *Screen) void {
    const list = c.WMCreatePLArray(null);
    var all: drawers.Iterator = .all(screen);
    while (all.next()) |drawer| {
        const main = mainIcon(drawer);
        const state = newDictionary();
        putText(state, "Name", main.wm_instance);
        putPosition(state, main.x_pos, main.y_pos);
        putCommands(state, main);
        plist.put(state, "Dock", describe(drawer));
        c.WMAddToPLArray(list, state);
        c.WMReleasePropList(state);
    }
    plist.put(screen.session_state.?, "Drawers", list);
}

// Restoring

fn complain(name: [*:0]const u8) void {
    common.warning(@src(), tr("bad value in dock state info:%s"), .{name});
}

fn complainAboutIcon(name: [*:0]const u8) void {
    common.warning(@src(), tr("bad value in docked icon state info %s"), .{name});
}

fn getText(dictionary: *PropList, name: [*:0]const u8) ?[*:0]const u8 {
    return textOf(get(dictionary, name));
}

/// Keeps what is there if it is missing.
fn restoreCommands(icon: *AppIcon, state: *PropList) void {
    if (has_drops) if (getText(state, "DropCommand")) |command| {
        icon.dnd_command = c.wstrdup(command);
    };
    if (getText(state, "PasteCommand")) |command| icon.paste_command = c.wstrdup(command);
}

fn iconFlag(state: *PropList, name: [*:0]const u8) bool {
    const value = get(state, name) orelse return false;
    if (textOf(value)) |text| return isYes(text);
    complainAboutIcon(name);
    return false;
}

fn dockFlag(state: *PropList, name: [*:0]const u8) bool {
    const value = get(state, name) orelse return false;
    if (textOf(value)) |text| return isYes(text);
    complain(name);
    return false;
}

/// It has the row `index` if its place is unknown.
fn restoreIcon(screen: *Screen, maybe: ?*PropList, kind: c_int, index: c_int) ?*AppIcon {
    const state = maybe orelse return null;
    const command = getText(state, "Command") orelse return null;
    var class: [*c]u8 = null;
    var instance: [*c]u8 = null;
    c.ParseWindowName(get(state, "Name") orelse return null, &instance, &class, "dock");
    defer c.wfree(class);
    defer c.wfree(instance);
    if (instance == null and class == null) return null;
    if (std.mem.orderZ(u8, command, "-") == .eq) return null;

    const icon: *AppIcon = c.wAppIconCreateForDock(screen, command, instance, class, c.TILE_NORMAL);
    mouse.listen(icon);
    restoreCommands(icon, state);
    icon.auto_launch = iconFlag(state, "AutoLaunch");
    icon.lock = iconFlag(state, "Lock");
    icon.forced_dock = iconFlag(state, "Forced");
    icon.buggy_app = iconFlag(state, "BuggyApplication");
    if (getText(state, "Position")) |text| {
        if (c.sscanf(text, "%hi,%hi", &icon.xindex, &icon.yindex) != 2) complainAboutIcon("Position");
        if (kind == c.WM_DOCK) icon.xindex = 0;
    } else {
        icon.yindex = @truncate(index);
        icon.xindex = 0;
    }
    const omnipresent = kind == c.WM_CLIP and iconFlag(state, "Omnipresent");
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
    c.wCoreConfigure(coreOf(icon), icon.x_pos, icon.y_pos, 0, 0);
    if (!dock.collapsed) c.wCoreMap(coreOf(icon));
    c.wRaiseFrame(coreOf(icon));
    dock.icon_count += 1;
}

/// The main icon, which is the same for all clips.
export fn wClipRestoreState(screen: *Screen, maybe: ?*PropList) *AppIcon {
    const icon = dock_file.createMainIcon(screen, c.WM_CLIP, null);
    const state = maybe orelse return icon;
    if (get(state, "Position")) |value| {
        if (textOf(value)) |text| {
            if (c.sscanf(text, "%i,%i", &icon.x_pos, &icon.y_pos) != 2) complain("Position");
            keepOnScreen(screen, &icon.x_pos, &icon.y_pos);
        } else complain("Position");
    }
    restoreCommands(icon, state);
    return icon;
}

fn keepOnScreen(screen: *Screen, x: *c_int, y: *c_int) void {
    if (!slots.isOnScreen(screen, x.*, y.*)) _ = c.wScreenKeepInside(screen, x, y, iconSize(), iconSize());
}

/// For the dock and for a clip.
export fn wDockRestoreState(screen: *Screen, maybe: ?*PropList, kind: c_int) *Dock {
    const dock = dock_file.wDockCreate(screen, kind, null);
    const state = maybe orelse return dock;
    if (get(state, "Position")) |value| {
        if (textOf(value)) |text| {
            if (c.sscanf(text, "%i,%i", &dock.x_pos, &dock.y_pos) != 2) complain("Position");
            var x = dock.x_pos;
            keepOnScreen(screen, &x, &dock.y_pos);
            if (kind == c.WM_CLIP) {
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

fn restorePrograms(dock: *Dock, state: *PropList) void {
    const screen: *Screen = dock.screen_ptr;
    var buffer: [64]u8 = undefined;
    const list = get(state, nameForHeight(&buffer, screen)) orelse get(state, applications) orelse return;
    if (c.WMIsPLArray(list) == 0) return;
    const count = c.WMGetPropListItemCount(list);
    if (count == 0) return;

    // The first one of the dock is its main icon, which can also be a program
    const default = mainIcon(dock);
    const is_dock = dock.type == c.WM_DOCK;
    if (is_dock) dock.icon_count = 0;
    var i: c_int = 0;
    while (i < count) : (i += 1) {
        if (dock.icon_count >= dock.max_icons) {
            common.warning(@src(), tr("there are too many icons stored in dock. Ignoring what doesn't fit"), .{});
            break;
        }
        const icon = restoreIcon(screen, c.WMGetFromPLArray(list, i), dock.type, dock.icon_count);
        dock.icon_array[@intCast(dock.icon_count)] = icon;
        if (icon) |known| show(dock, known) else if (is_dock and dock.icon_count == 0) dock.icon_count = 1;
    }

    if (dock.icon_array[0] == null) {
        default.x_pos = dock.x_pos;
        default.y_pos = dock.y_pos;
        dock_file.useLevel(dock, default);
        dock.icon_array[0] = default;
        c.wCoreMove(coreOf(default), dock.x_pos, dock.y_pos);
    } else if (mainIcon(dock) != default) {
        // The clip can be a part of the dock
        if (dock_file.isMainClipIcon(default)) screen.clip_icon = mainIcon(dock);
        c.wAppIconDestroy(default);
    }
}

export fn wDrawersRestoreState(screen: *Screen) void {
    const session: *PropList = screen.session_state orelse return;
    const list = get(session, "Drawers") orelse return;
    var i: c_int = 0;
    while (i < c.WMGetPropListItemCount(list)) : (i += 1) {
        const state: *PropList = c.WMGetFromPLArray(list, i) orelse continue;
        if (c.WMIsPLDictionary(state) != 0) restoreDrawer(screen, state);
    }
}

fn restoreDrawer(screen: *Screen, state: *PropList) void {
    const dock: *const Dock = screen.dock;
    const drawer = dock_file.wDockCreate(screen, c.WM_DRAWER, getText(state, "Name"));
    const main = mainIcon(drawer);
    restoreCommands(main, state);
    if (getText(state, "Position")) |text| {
        var x: c_int = 0;
        var y: c_int = 0;
        if (c.sscanf(text, "%i,%i", &x, &y) != 2) complain("Position");
        // The screen may have been bigger before
        const row = @min(@divTrunc(y -% dock.y_pos, iconSize()), dock.max_icons - 1);
        dock_file.move(drawer, dock.x_pos, position(dock.y_pos, row));
    } else complain("Position");

    // It follows the dock, no matter what
    drawer.lowered = dock.lowered;
    dock_file.useLevel(drawer, main);
    c.wRaiseFrame(coreOf(main));

    const its_dock = get(state, "Dock") orelse return;
    drawer.auto_collapse = drawerFlag(its_dock, "AutoCollapse");
    drawer.collapsed = drawer.auto_collapse or drawerFlag(its_dock, "Collapsed");
    drawer.auto_raise_lower = dock.auto_raise_lower;
    drawer.attract_icons = drawerFlag(its_dock, "AutoAttractIcons");
    if (drawer.attract_icons) screen.attracting_drawer = drawer;

    const list = get(its_dock, applications) orelse return;
    if (c.WMIsPLArray(list) == 0) return;
    var i: c_int = 0;
    while (i < c.WMGetPropListItemCount(list)) : (i += 1) {
        if (drawer.icon_count >= drawer.max_icons) {
            common.warning(@src(), tr("there are too many icons stored in drawer. Ignoring what doesn't fit"), .{});
            break;
        }
        const icon = restoreIcon(screen, c.WMGetFromPLArray(list, i), c.WM_DRAWER, drawer.icon_count) orelse continue;
        drawer.icon_array[@intCast(drawer.icon_count)] = icon;
        // The dock may be on the other side now
        drawers.useSide(drawer, icon);
        show(drawer, icon);
    }
    drawers.number(drawer);
}

fn drawerFlag(state: *PropList, name: [*:0]const u8) bool {
    return isYes(getText(state, name) orelse return false);
}
