//! The menus of the dock, of the clip and of drawers. There is one for each kind, which is
//! adapted to the icon each time it opens.

const std = @import("std");
const Arguments = @import("base").words.Arguments;
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const dialogs = @import("dialogs.zig");
const leaders = @import("leaders.zig");
const dock_file = @import("dock.zig");
const docksettings = @import("docksettings.zig");
const drawers = @import("drawers.zig");
const hide = @import("hide.zig");
const icon_zig = @import("icon.zig");
const iconpaint = @import("iconpaint.zig");
const launching = @import("docklaunch.zig");
const slide = @import("slide.zig");
const shortName = @import("appicon.zig").shortName;
const slots = @import("dockslots.zig");
const x11_client = @import("x11/client.zig");
const appicons = @import("appicon.zig");
const applications = @import("application.zig");
const events = @import("x11/events.zig");
const global = @import("global.zig");
const menupaint = @import("menupaint.zig");
const menus = @import("menu.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const windows = @import("window.zig");
const workspace_zig = @import("workspace.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;

const AppIcon = dock_file.AppIcon;
const Dock = dock_file.Dock;
const Menu = menus.Menu;
const Entry = menus.Entry;
const Screen = dock_file.Screen;
const coreOf = dock_file.coreOf;
const iconSize = dock_file.iconSize;
const position = dock_file.position;
const programsOf = dock_file.programsOf;
const screenOf = dock_file.screenOf;

const Icons = std.ArrayList(*AppIcon);

// Questions

/// While the user answers one, the docks do not react and no workspace is deleted, so that all
/// docks stay. Programs can end, and their icons with them if they are not docked or only
/// attracted: use common.retain() for an icon and look at `destroyed`.
pub const Question = struct {
    before: @TypeOf(global.program.state),

    pub fn begin() Question {
        const state = &global.program.state;
        const before = state.*;
        if (before == .normal) state.* = .modal;
        return .{ .before = before };
    }

    pub fn end(question: Question) void {
        global.program.state = question.before;
    }
};

pub fn askForText(screen: *Screen, title: [*:0]const u8, message: [*:0]const u8, text: *[*c]u8) bool {
    const question: Question = .begin();
    defer question.end();
    return dialogs.wInputDialog(screen, title, message, text) != 0;
}

fn confirms(screen: *Screen, title: [*:0]const u8, message: [*:0]const u8) bool {
    const question: Question = .begin();
    defer question.end();
    return dialogs.wMessageDialog(screen, title, message, tr("OK"), tr("Cancel"), null) == dialogs.Answer.default;
}

// What the entries do

fn dockOf(entry: *const Entry) *Dock {
    return @ptrCast(@alignCast(entry.clientdata));
}

fn iconOf(entry: *const Entry) *AppIcon {
    return @ptrCast(@alignCast(entry.clientdata));
}

const Callback = fn ([*c]Menu, [*c]Entry) callconv(.c) void;

fn callback(comptime function: fn (*Menu, *Entry) void) Callback {
    return struct {
        fn call(menu: [*c]Menu, entry: [*c]Entry) callconv(.c) void {
            function(menu, entry);
        }
    }.call;
}

/// The selected ones.
fn selectedOf(dock: *const Dock) Icons {
    var icons: Icons = .empty;
    for (programsOf(dock)) |maybe| if (maybe) |icon| if (icon.icon.*.selected) icons.append(gpa, icon) catch common.oom();
    return icons;
}

/// Or this one, if none is selected.
fn meantBy(entry: *const Entry) Icons {
    const icon = iconOf(entry);
    var icons = selectedOf(icon.dock);
    if (icons.items.len == 0) icons.append(gpa, icon) catch common.oom();
    return icons;
}

fn renameWorkspace(_: *Menu, entry: *Entry) void {
    const screen: *Screen = dockOf(entry).screen_ptr;
    const number = screen.current_workspace;
    var name: [*c]u8 = common.copyText(screen.workspaces[@intCast(number)].*.name);
    defer common.free(name);
    var message: [128]u8 = undefined;
    _ = c.snprintf(&message, message.len, tr("Type the name for workspace %i:"), number + 1);
    if (askForText(screen, tr("Rename Workspace"), @ptrCast(&message), &name)) workspace_zig.wWorkspaceRename(screen, number, name);
}

fn toggleOmnipresent(_: *Menu, entry: *Entry) void {
    const screen = screenOf(iconOf(entry));
    var icons = meantBy(entry);
    defer icons.deinit(gpa);
    var failed: usize = 0;
    for (icons.items) |icon| {
        if (dock_file.wClipMakeIconOmnipresent(icon, @intFromBool(!icon.omnipresent)) == dock_file.outcome.failed) {
            failed += 1;
        } else if (icon.icon.*.selected) icon_zig.wIconSelect(icon.icon);
    }
    if (failed == 0) return;
    const message = if (failed > 1)
        tr("Some icons cannot be made omnipresent. Please make sure that no other icon is " ++
            "docked in the same positions on the other workspaces and the Clip is not full in some workspace.")
    else
        tr("Icon cannot be made omnipresent. Please make sure that no other icon is " ++
            "docked in the same position on the other workspaces and the Clip is not full in some workspace.");
    _ = dialogs.wMessageDialog(screen, tr("Warning"), message, tr("OK"), null, null);
}

fn removeIcons(_: *Menu, entry: *Entry) void {
    const clicked = iconOf(entry);
    const dock: *Dock = clicked.dock;
    var icons = selectedOf(dock);
    defer icons.deinit(gpa);
    if (icons.items.len > 0) {
        for (icons.items) |icon| common.retain(icon);
        const title = if (dock.type == dock_file.kinds.clip) tr("Workspace Clip") else tr("Drawer");
        const confirmed = confirms(dock.screen_ptr, title, tr("All selected icons will be removed!"));
        // Some programs may have ended meanwhile
        var count: usize = 0;
        for (icons.items) |icon| {
            if (!icon.destroyed) {
                icons.items[count] = icon;
                count += 1;
            }
            common.release(icon);
        }
        icons.shrinkRetainingCapacity(count);
        if (!confirmed) return;
    } else {
        if (clicked.xindex == 0 and clicked.yindex == 0) return;
        icons.append(gpa, clicked) catch common.oom();
    }
    dock_file.takeAllOut(dock, icons.items);
    if (dock.type == dock_file.kinds.drawer) drawers.closeGaps(dock);
}

/// Those that are only there because they were attracted.
fn keepIcons(_: *Menu, entry: *Entry) void {
    const clicked = iconOf(entry);
    var icons = selectedOf(clicked.dock);
    defer icons.deinit(gpa);
    if (icons.items.len == 0 and !dock_file.isMainClipIcon(clicked)) {
        if (clicked.command == null and !clicked.editing and dock_file.askForCommand(clicked, tr("Keep Icon")) != .told) return;
        icons.append(gpa, clicked) catch common.oom();
    }
    for (icons.items) |icon| {
        const image: *icon_zig.Icon = icon.icon;
        if (image.selected) icon_zig.wIconSelect(image);
        if (icon.attracted and icon.command != null) {
            icon.attracted = false;
            if (image.shadowed) {
                image.shadowed = false;
                iconpaint.wIconPaint(image);
            }
        }
        appicons.save_appicon(icon);
    }
}

fn select(menu: *Menu, entry: *Entry) void {
    icon_zig.wIconSelect(iconOf(entry).icon);
    menupaint.wMenuPaint(menu);
}

/// Or none, if some are.
fn selectAll(menu: *Menu, entry: *Entry) void {
    const dock: *Dock = iconOf(entry).dock;
    var selected = selectedOf(dock);
    defer selected.deinit(gpa);
    if (selected.items.len == 0) {
        for (programsOf(dock)) |maybe| if (maybe) |icon| icon_zig.wIconSelect(icon.icon);
    } else for (selected.items) |icon| icon_zig.wIconSelect(icon.icon);
    menupaint.wMenuPaint(menu);
}

/// All that are in no dock, as long as there is room.
fn attractIcons(_: *Menu, entry: *Entry) void {
    const dock: *Dock = iconOf(entry).dock;
    var next: ?*AppIcon = dock.screen_ptr.*.app_icon_list;
    while (next) |icon| : (next = icon.next) {
        var column: c_int = undefined;
        var row: c_int = undefined;
        if (icon.docked or slots.wDockFindFreeSlot(dock, &column, &row) == 0) continue;
        const x = position(dock.x_pos, column);
        const y = position(dock.y_pos, row);
        if (icon.x_pos != x or icon.y_pos != y) slide.move_window(coreOf(icon).window, icon.x_pos, icon.y_pos, x, y);
        icon.attracted = true;
        icon.icon.*.shadowed = true;
        _ = dock_file.wDockAttachIcon(dock, icon, column, row);
        if (dock.collapsed or !dock.mapped) cores.wCoreUnmap(coreOf(icon));
    }
}

fn moveToWorkspace(_: *Menu, entry: *Entry) void {
    const clicked = iconOf(entry);
    const screen = screenOf(clicked);
    if (entry.order == screen.current_workspace) return;
    const from: *Dock = clicked.dock;
    const to: *Dock = screen.workspaces[@intCast(entry.order)].*.clip;
    var icons = selectedOf(from);
    defer icons.deinit(gpa);
    if (icons.items.len == 0 and !dock_file.isMainClipIcon(clicked)) icons.append(gpa, clicked) catch common.oom();
    for (icons.items) |icon| {
        var column: c_int = undefined;
        var row: c_int = undefined;
        if (slots.wDockFindFreeSlot(to, &column, &row) == 0) continue;
        _ = dock_file.wDockMoveIconBetweenDocks(from, to, icon, column, row);
        cores.wCoreUnmap(coreOf(icon));
    }
}

fn addDrawer(_: *Menu, entry: *Entry) void {
    drawers.add(screenOf(iconOf(entry)));
}

fn removeDrawer(_: *Menu, entry: *Entry) void {
    const drawer: *Dock = iconOf(entry).dock;
    if (drawer.icon_count > 2 and !confirms(drawer.screen_ptr, tr("Drawer"), tr("All icons in this drawer will be detached!"))) return;
    drawers.destroy(drawer);
}

fn launch(_: *Menu, entry: *Entry) void {
    launching.launch(iconOf(entry), .click);
}

fn openSettings(_: *Menu, entry: *Entry) void {
    const icon = iconOf(entry);
    if (!icon.editing) docksettings.ShowDockAppSettingsPanel(icon);
}

fn unhideHere(_: *Menu, entry: *Entry) void {
    hide.wUnhideApplication(objects.wApplicationOf(iconOf(entry).icon.*.owner.*.main_window), c.False, c.True);
}

fn hideOrUnhide(_: *Menu, entry: *Entry) void {
    const icon = iconOf(entry);
    const leader = icon.icon.*.owner.*.main_window;
    const application: *applications.Application = objects.wApplicationOf(leader).?;
    if (!application.flags.hidden) return hide.wHideApplication(application);
    workspace_zig.wWorkspaceChange(screenOf(icon), application.last_workspace);
    // It may have quit meanwhile
    hide.wUnhideApplication(objects.wApplicationOf(leader), c.False, c.False);
}

fn kill(menu: *Menu, entry: *Entry) void {
    const state = &global.program.state;
    if (state.* != .normal) return;
    state.* = .modal;
    defer state.* = .normal;

    const icon = iconOf(entry);
    const screen: *Screen = menu.menu.*.screen_ptr;
    // The program may end while we ask
    common.retain(icon);
    defer common.release(icon);
    icon.editing = true;
    defer icon.editing = false;
    const group = groupOf(screen, icon);
    if (preferences.dont_confirm_kill == 0) {
        const question = questionFor(icon);
        defer gpa.free(question);
        if (dialogs.wMessageDialog(screen, tr("Kill Application"), question, tr("Yes"), tr("No"), null) != dialogs.Answer.default) return;
    }

    if (group) |known| {
        var next: ?*windows.Window = screen.focused_window;
        while (next) |window| {
            next = window.prev;
            if (window.fake_group == known) x11_client.wClientKill(window);
        }
    } else if (!icon.destroyed and icon.icon.*.owner != null) x11_client.wClientKill(icon.icon.*.owner);
}

/// The windows of a program without a leader.
fn groupOf(screen: *Screen, icon: *const AppIcon) [*c]leaders.Group {
    if (icon.icon.*.owner != null) return icon.icon.*.owner.*.fake_group;
    for (leaders.all(screen)) |group| {
        if (group.leader == icon.main_window) return group;
    }
    return null;
}

fn questionFor(icon: *const AppIcon) [:0]u8 {
    const command: ?[*:0]const u8 = icon.command;
    const words: Arguments = .of(std.mem.span(command orelse ""));
    defer words.free();
    const instance: ?[*:0]const u8 = icon.wm_instance;
    const name = if (words.list.len > 0) shortName(words.list[0].?) else std.mem.span(instance orelse "");
    return std.fmt.allocPrintSentinel(gpa, "{s}{s}", .{
        name,
        tr(" will be forcibly closed.\nAny unsaved changes will be lost.\nPlease confirm."),
    }, 0) catch common.oom();
}

// The options

fn toggleLowered(menu: *Menu, entry: *Entry) void {
    const dock = dockOf(entry);
    dock_file.toggleLowered(dock);
    entry.flags.indicator_on = !dock.lowered;
    menupaint.wMenuPaint(menu);
}

fn toggleCollapsed(menu: *Menu, entry: *Entry) void {
    const dock = dockOf(entry);
    dock_file.toggleCollapsed(dock);
    entry.flags.indicator_on = dock.collapsed;
    menupaint.wMenuPaint(menu);
}

fn toggleAutoCollapse(menu: *Menu, entry: *Entry) void {
    const dock = dockOf(entry);
    dock.auto_collapse = !dock.auto_collapse;
    entry.flags.indicator_on = dock.auto_collapse;
    menupaint.wMenuPaint(menu);
}

/// Not for the dock.
fn toggleAutoRaise(menu: *Menu, entry: *Entry) void {
    const dock = dockOf(entry);
    dock.auto_raise_lower = !dock.auto_raise_lower;
    entry.flags.indicator_on = dock.auto_raise_lower;
    menupaint.wMenuPaint(menu);
}

/// Either the clips do it, or one of the drawers. The menus are adapted when they open.
fn toggleAttracting(menu: *Menu, entry: *Entry) void {
    const dock = dockOf(entry);
    const screen: *Screen = dock.screen_ptr;
    const starts = !dock.attract_icons;
    dock.attract_icons = starts;
    entry.flags.indicator_on = starts;
    menupaint.wMenuPaint(menu);
    if (!starts) return;

    const is_drawer = dock.type == dock_file.kinds.drawer;
    if (is_drawer and !preferences.flags.noclip) {
        for (screen.workspaces[0..@intCast(screen.workspace_count)]) |workspace| workspace.*.clip.*.attract_icons = false;
    }
    if (screen.attracting_drawer != null) screen.attracting_drawer.*.attract_icons = false;
    dock.attract_icons = true;
    screen.attracting_drawer = if (is_drawer) dock else null;
}

fn setAutoRaise(dock: *Dock, yes: bool) void {
    dock.auto_raise_lower = yes;
    // Their menu shows it
    var others: drawers.Iterator = .of(dock);
    while (others.next()) |drawer| drawer.auto_raise_lower = yes;
}

fn putAmongWindows(_: *Menu, entry: *Entry) void {
    const dock = dockOf(entry);
    if (entry.flags.indicator_on) return;
    if (dock.auto_raise_lower) setAutoRaise(dock, false) else dock_file.toggleLowered(dock);
    entry.flags.indicator_on = true;
}

fn raiseAndLower(_: *Menu, entry: *Entry) void {
    const dock = dockOf(entry);
    if (entry.flags.indicator_on) return;
    if (!dock.lowered) dock_file.toggleLowered(dock);
    setAutoRaise(dock, true);
    entry.flags.indicator_on = true;
}

fn keepOnTop(_: *Menu, entry: *Entry) void {
    const dock = dockOf(entry);
    if (entry.flags.indicator_on) return;
    setAutoRaise(dock, false);
    dock_file.toggleLowered(dock);
    entry.flags.indicator_on = true;
}

// Making them

/// The order is that in which they are adapted.
pub fn create(screen: *Screen, kind: c_int) *Menu {
    const shared = switch (kind) {
        dock_file.kinds.clip => &screen.clip_menu,
        dock_file.kinds.drawer => &screen.drawer_menu,
        else => null,
    };
    if (shared) |known| if (known.* != null) return known.*;

    const menu: *Menu = menus.wMenuCreate(screen, null, c.False);
    if (shared == null) {
        const options = add(menu, tr("Dock position"), null);
        if (screen.dock_pos_menu == null) screen.dock_pos_menu = createPositions(screen);
        menus.wMenuEntrySetCascade(menu, options, screen.dock_pos_menu);
        if (!preferences.flags.nodrawer) _ = add(menu, tr("Add a drawer"), callback(addDrawer));
    } else {
        const is_clip = kind == dock_file.kinds.clip;
        const options = add(menu, if (is_clip) tr("Clip Options") else tr("Drawer options"), null);
        if (screen.clip_options == null) screen.clip_options = createOptions(screen);
        menus.wMenuEntrySetCascade(menu, options, screen.clip_options);
        if (is_clip) _ = addVarying(menu, tr("Rename Workspace"), callback(renameWorkspace));
        _ = addMarked(menu, tr("Selected"), callback(select), menus.signs.check, true);
        _ = addVarying(menu, tr("Select All Icons"), callback(selectAll));
        _ = addVarying(menu, tr("Keep Icon"), callback(keepIcons));
        if (is_clip) {
            const workspaces = addVarying(menu, tr("Move Icon To"), null);
            screen.clip_submenu = createWorkspaces(screen);
            menus.wMenuEntrySetCascade(menu, workspaces, screen.clip_submenu);
        }
        _ = addVarying(menu, tr("Remove Icon"), callback(removeIcons));
        _ = add(menu, tr("Attract Icons"), callback(attractIcons));
    }
    _ = add(menu, tr("Launch"), callback(launch));
    _ = addVarying(menu, tr("Unhide Here"), callback(unhideHere));
    _ = addVarying(menu, tr("Hide"), callback(hideOrUnhide));
    _ = add(menu, tr("Settings..."), callback(openSettings));
    _ = addVarying(menu, tr("Kill"), callback(kill));
    if (shared) |known| known.* = menu;
    return menu;
}

fn add(menu: *Menu, text: [*:0]const u8, function: ?*const Callback) *Entry {
    return menus.wMenuInsertCallback(menu, -1, text, function, null);
}

/// It gets one of several texts later, which nobody frees.
fn addVarying(menu: *Menu, text: [*:0]const u8, function: ?*const Callback) *Entry {
    const entry = add(menu, text, function);
    common.free(entry.text);
    setText(entry, text);
    return entry;
}

fn setText(entry: *Entry, text: [*:0]const u8) void {
    entry.text = @constCast(text);
}

fn addMarked(menu: *Menu, text: [*:0]const u8, function: *const Callback, kind: c_int, on: bool) *Entry {
    const entry = add(menu, text, function);
    entry.flags.indicator = true;
    entry.flags.indicator_on = on;
    entry.flags.indicator_type = @intCast(kind);
    return entry;
}

fn realize(menu: *Menu) void {
    menu.flags.realized = false;
    menupaint.wMenuRealize(menu);
}

fn createPositions(screen: *Screen) *Menu {
    const menu: *Menu = menus.wMenuCreate(screen, null, c.False);
    _ = addMarked(menu, tr("Normal"), callback(putAmongWindows), menus.signs.diamond, false);
    _ = addMarked(menu, tr("Auto raise & lower"), callback(raiseAndLower), menus.signs.diamond, false);
    _ = addMarked(menu, tr("Keep on Top"), callback(keepOnTop), menus.signs.diamond, false);
    realize(menu);
    return menu;
}

fn createOptions(screen: *Screen) *Menu {
    const menu: *Menu = menus.wMenuCreate(screen, null, c.False);
    _ = addMarked(menu, tr("Keep on Top"), callback(toggleLowered), menus.signs.check, true);
    _ = addMarked(menu, tr("Collapsed"), callback(toggleCollapsed), menus.signs.check, true);
    _ = addMarked(menu, tr("Autocollapse"), callback(toggleAutoCollapse), menus.signs.check, true);
    _ = addMarked(menu, tr("Autoraise"), callback(toggleAutoRaise), menus.signs.check, true);
    _ = addMarked(menu, tr("Autoattract Icons"), callback(toggleAttracting), menus.signs.check, true);
    realize(menu);
    return menu;
}

fn createWorkspaces(screen: *Screen) *Menu {
    const menu: *Menu = menus.wMenuCreate(screen, null, c.False);
    _ = menus.wMenuInsertCallback(menu, -1, "", callback(moveToWorkspace), screen.clip_icon);
    realize(menu);
    return menu;
}

// Opening them

const Walk = struct {
    menu: *Menu,
    index: c_int = -1,

    fn next(walk: *Walk) *Entry {
        walk.index += 1;
        return walk.menu.entries[@intCast(walk.index)];
    }

    fn nextFor(walk: *Walk, icon: *AppIcon) *Entry {
        const entry = walk.next();
        entry.clientdata = icon;
        return entry;
    }

    fn enable(walk: Walk, yes: bool) void {
        menus.wMenuSetEnabled(walk.menu, walk.index, @intFromBool(yes));
    }

    fn mark(walk: *Walk, dock: *Dock, on: bool) void {
        const entry = walk.next();
        entry.flags.indicator_on = on;
        entry.clientdata = dock;
    }
};

pub fn open(dock: *Dock, icon: *AppIcon, event: *events.Event) void {
    const screen: *Screen = dock.screen_ptr;
    const menu: *Menu = dock.menu;
    var walk: Walk = .{ .menu = menu, .index = 0 };
    if (dock.type == dock_file.kinds.dock) {
        updatePositions(screen.dock_pos_menu, dock);
        if (!preferences.flags.nodrawer) {
            _ = walk.nextFor(icon);
            walk.enable(true);
        }
    } else updateClipPart(&walk, dock, icon);
    updateProgramPart(&walk, icon);
    realize(menu);

    const x = if (dock.type != dock_file.kinds.dock)
        centered(screen, menu, event)
    else if (dock.on_right_side)
        dock.x_pos + iconSize() - menu.frame.*.core.*.width - 3
    else
        dock.x_pos;
    show(menu, x, event);
}

pub fn centered(screen: *const Screen, menu: *const Menu, event: *const events.Event) c_int {
    const width = menu.frame.*.core.*.width;
    const x = event.x_root - @divTrunc(width, 2) - 1;
    if (x < 0) return 0;
    return if (x + width > screen.scr_width - 2) screen.scr_width - width - 4 else x;
}

/// The button can stay pressed to choose an entry.
pub fn show(menu: *Menu, x: c_int, event: *events.Event) void {
    menus.wMenuMapAt(menu, x, event.y_root + 2, c.False);
    event.send_event = c.True;
    const descriptor = &menu.menu.*.descriptor;
    descriptor.handle_mousedown.?(descriptor, event);
}

fn updatePositions(menu: *Menu, dock: *Dock) void {
    var walk: Walk = .{ .menu = menu };
    walk.mark(dock, dock.lowered and !dock.auto_raise_lower);
    walk.mark(dock, dock.auto_raise_lower);
    walk.mark(dock, !dock.lowered);
}

fn updateOptions(menu: *Menu, dock: *Dock) void {
    const is_clip = dock.type == dock_file.kinds.clip;
    var walk: Walk = .{ .menu = menu };
    walk.mark(dock, !dock.lowered);
    walk.enable(is_clip);
    walk.mark(dock, dock.collapsed);
    walk.mark(dock, dock.auto_collapse);
    walk.mark(dock, dock.auto_raise_lower);
    walk.enable(dock.lowered and is_clip);
    walk.mark(dock, dock.attract_icons);
    realize(menu);
}

fn updateClipPart(walk: *Walk, dock: *Dock, icon: *AppIcon) void {
    const screen: *Screen = dock.screen_ptr;
    const is_clip = dock.type == dock_file.kinds.clip;
    const is_main_clip = dock_file.isMainClipIcon(icon);
    updateOptions(screen.clip_options, dock);
    var selected = selectedOf(dock);
    defer selected.deinit(gpa);
    const count = selected.items.len;
    const has_programs = dock.icon_count > 1;

    if (is_clip) {
        const entry = walk.next();
        entry.callback = if (is_main_clip) callback(renameWorkspace) else callback(toggleOmnipresent);
        entry.clientdata = if (is_main_clip) dock else icon;
        entry.flags.indicator = !is_main_clip and count == 0;
        if (entry.flags.indicator) {
            entry.flags.indicator_on = icon.omnipresent;
            entry.flags.indicator_type = menus.signs.check;
        }
        setText(entry, if (is_main_clip) tr("Rename Workspace") else if (count > 0) tr("Toggle Omnipresent") else tr("Omnipresent"));
    }
    walk.nextFor(icon).flags.indicator_on = icon.icon.*.selected;
    walk.enable(!is_main_clip and !drawers.isMainIcon(icon));
    setText(walk.nextFor(icon), if (count > 0) tr("Unselect All Icons") else tr("Select All Icons"));
    walk.enable(has_programs);
    setText(walk.nextFor(icon), if (count > 1) tr("Keep Icons") else tr("Keep Icon"));
    walk.enable(has_programs);
    if (is_clip) {
        setText(walk.next(), if (count > 1) tr("Move Icons To") else tr("Move Icon To"));
        updateWorkspaces(screen.clip_submenu, icon);
        walk.enable(!icon.omnipresent);
    }
    setText(walk.nextFor(icon), if (count > 1) tr("Remove Icons") else tr("Remove Icon"));
    walk.enable(has_programs);
    _ = walk.nextFor(icon);
}

/// Icons can go to the other ones.
fn updateWorkspaces(menu: *Menu, icon: *AppIcon) void {
    const screen = screenOf(icon);
    for (screen.workspaces[0..@intCast(screen.workspace_count)], 0..) |workspace, i| {
        const name = workspace.*.name;
        const number: c_int = @intCast(i);
        if (number < menu.entry_no) {
            const entry: *Entry = menu.entries[i];
            if (std.mem.orderZ(u8, entry.text, name) != .eq) {
                common.free(entry.text);
                entry.text = common.copyText(name);
                menu.flags.realized = false;
            }
            entry.clientdata = icon;
        } else {
            _ = menus.wMenuInsertCallback(menu, -1, name, callback(moveToWorkspace), icon);
            menu.flags.realized = false;
        }
        menus.wMenuSetEnabled(menu, number, @intFromBool(number != screen.current_workspace));
    }
    if (!menu.flags.realized) menupaint.wMenuRealize(menu);
}

fn updateProgramPart(walk: *Walk, icon: *AppIcon) void {
    const owner: ?*windows.Window = icon.icon.*.owner;
    const application: ?*applications.Application = if (owner) |window| objects.wApplicationOf(window.main_window) else null;
    const is_running = icon.running and owner != null;
    const is_hidden = application != null and application.?.flags.hidden;

    _ = walk.nextFor(icon);
    walk.enable(icon.command != null);
    setText(walk.nextFor(icon), if (is_hidden) tr("Unhide Here") else tr("Bring Here"));
    walk.enable(is_running);
    setText(walk.nextFor(icon), if (is_hidden) tr("Unhide") else tr("Hide"));
    walk.enable(is_running);
    _ = walk.nextFor(icon);
    walk.enable(!icon.editing and !preferences.flags.noupdates);

    const last = walk.nextFor(icon);
    const is_drawer = drawers.isMainIcon(icon);
    last.callback = if (is_drawer) callback(removeDrawer) else callback(kill);
    setText(last, if (is_drawer) tr("Remove drawer") else tr("Kill"));
    walk.enable(is_drawer or is_running);
}
