//! The menu with all windows. It is opened alone, or it is a submenu of the root menu. It
//! exists from then on and follows what happens to the windows.

const std = @import("std");
const common = @import("common.zig");
const fonts = @import("fonts.zig");
const gnustep = @import("gnustep.zig");
const icons = @import("icon.zig");
const keybindings = @import("keybindings.zig");
const menupaint = @import("menupaint.zig");
const menus = @import("menu.zig");
const notifications = @import("notifications.zig");
const objects = @import("x11/objects.zig");
const pixmaps = @import("pixmap.zig");
const screens = @import("screen.zig");
const shortcuts = @import("shortcuts.zig");
const stacking = @import("stacking.zig");
const wdefaults = @import("wdefaults.zig");
const windowfocus = @import("windowfocus.zig");
const windows = @import("window.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const isOmnipresent = common.isOmnipresent;

/// What has happened to a window.
pub const news = struct {
    pub const added: c_int = 0;
    pub const removed: c_int = 1;
    pub const renamed: c_int = 2;
    pub const moved: c_int = 3;
    pub const changed: c_int = 4;
};

/// With the shortcut of the mark and the name of the workspace.
const longest_right_text = c.MAX_WORKSPACENAME_WIDTH + keybindings.text_size + 16;

/// For wMenuInsertCallback().
const at_end = -1;

fn isGnustepMenu(window: *const windows.Window) bool {
    const attributes = window.wm_gnustep_attr orelse return false;
    return attributes.*.flags & gnustep.given.window_level != 0 and
        (attributes.*.window_level == gnustep.level.main_menu or attributes.*.window_level == gnustep.level.submenu);
}

fn windowOf(entry: *const menus.Entry) *windows.Window {
    return @ptrCast(@alignCast(entry.clientdata));
}

fn indexOf(menu: *const menus.Menu, window: *const windows.Window) ?usize {
    for (0..@intCast(menu.entry_no)) |i| {
        if (menu.entries[i].*.clientdata == @as(?*const anyopaque, window)) return i;
    }
    return null;
}

/// The windows are sorted by workspace, a new one comes before the others of its workspace.
/// Those that are on all workspaces are at the end. The entry of the window itself does not
/// count, it is about to be removed.
fn placeFor(menu: *const menus.Menu, window: *const windows.Window) c_int {
    if (isOmnipresent(window)) return at_end;
    var moves_down = false;
    for (0..@intCast(menu.entry_no)) |i| {
        const other = windowOf(menu.entries[i]);
        if (other == window) {
            moves_down = true;
        } else if (isOmnipresent(other) or other.frame.*.workspace >= window.frame.*.workspace) {
            return cast(c_int, i) - @intFromBool(moves_down);
        }
    }
    return at_end;
}

fn iconFor(screen: *screens.Screen, window: *windows.Window) ?*pixmaps.Pixmap {
    const size = @max(fonts.get(screen.menu_entry_font).height + 2, 12);
    const image = icons.wIconValidateIconSize(findImage(screen, window, size) orelse return null, size) orelse return null;
    const pixmap = gpa.create(pixmaps.Pixmap) catch common.oom();
    pixmap.* = std.mem.zeroInit(pixmaps.Pixmap, .{ .picture = image, .width = image.*.width, .height = image.*.height });
    return pixmap;
}

/// The icon of the program if it has one, else that of the window.
fn findImage(screen: *screens.Screen, window: *windows.Window, size: c_int) ?*c.RImage {
    if (objects.wApplicationOf(window.main_window)) |application| {
        if (application.app_icon) |app_icon| if (app_icon.*.icon) |icon| {
            if (icon.*.file_image) |image| return c.RRetainImage(image);
        };
    }
    if (!common.hasAttribute(window, "always_user_icon")) {
        if (window.net_icon_image) |image| return c.RRetainImage(image);
    }
    return wdefaults.get_icon_image(screen, window.wm_instance, window.wm_class, size);
}

/// The title as it fits. No more than `limit` bytes are measured, with the zero at the end.
fn titleOf(screen: *screens.Screen, window: *const windows.Window, comptime limit: usize) [*:0]u8 {
    var buffer: [limit]u8 = undefined;
    const title: [*:0]const u8 = if (window.frame.*.title) |title| title else c.DEF_WINDOW_TITLE;
    return fonts.shorten(fonts.get(screen.menu_entry_font), common.cut(&buffer, std.mem.span(title)), c.MAX_WINDOWLIST_WIDTH);
}

/// The mark of the window and its workspace.
fn writeRightText(entry: *menus.Entry, screen: *const screens.Screen, window: *const windows.Window) void {
    const mark: ?[*:0]u8 = if (window.mark_key_label) |label| shortcuts.show(label) else null;
    defer common.free(mark);
    const workspace: [*c]const u8 = if (isOmnipresent(window)) "*" else screen.workspaces[@intCast(window.frame.*.workspace)].*.name;
    if (mark) |label| {
        _ = c.snprintf(entry.rtext, longest_right_text, "[%s] [%s]", label, workspace);
    } else {
        _ = c.snprintf(entry.rtext, longest_right_text, "[%s]", workspace);
    }
}

fn setIndicator(entry: *menus.Entry, kind: u8) void {
    entry.flags.indicator_type = kind;
    entry.flags.indicator_on = true;
}

fn windowChosen(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    windowfocus.wWindowSingleFocus(windowOf(entry));
}

fn add(menu: *menus.Menu, screen: *screens.Screen, window: *windows.Window) void {
    const title = titleOf(screen, window, c.MAX_MENU_TEXT_LENGTH + 6);
    const entry: *menus.Entry = menus.wMenuInsertCallback(menu, placeFor(menu, window), title, windowChosen, window);
    common.free(title);
    entry.icon = iconFor(screen, window);
    entry.rtext = common.allocate(u8, longest_right_text).ptr;
    writeRightText(entry, screen, window);
    entry.flags.indicator = true;
    if (window.flags.hidden) {
        setIndicator(entry, menus.signs.hidden);
    } else if (window.flags.miniaturized) {
        setIndicator(entry, menus.signs.miniwindow);
    } else if (window.flags.focused) {
        setIndicator(entry, menus.signs.diamond);
    } else if (window.flags.shaded) {
        setIndicator(entry, menus.signs.shaded);
    }
}

/// To another place, because the workspace of the window has changed.
fn move(menu: *menus.Menu, index: usize, screen: *screens.Screen, window: *windows.Window) void {
    const entry: *menus.Entry = menu.entries[index];
    writeRightText(entry, screen, window);
    const old = entry.*;
    // They are not destroyed with the entry
    entry.text = null;
    entry.rtext = null;
    entry.icon = null;
    const place = placeFor(menu, window);
    menus.wMenuRemoveItem(menu, @intCast(index));

    const new: *menus.Entry = menus.wMenuInsertCallback(menu, place, old.text, windowChosen, window);
    common.free(old.text);
    new.rtext = old.rtext;
    new.icon = old.icon;
    new.flags.indicator = true;
    new.flags.indicator_type = old.flags.indicator_type;
    new.flags.indicator_on = old.flags.indicator_on;
}

fn showState(entry: *menus.Entry, window: *const windows.Window) void {
    if (window.flags.hidden) {
        setIndicator(entry, menus.signs.hidden);
    } else if (window.flags.miniaturized) {
        setIndicator(entry, menus.signs.miniwindow);
    } else if (window.flags.shaded and !window.flags.focused) {
        setIndicator(entry, menus.signs.shaded);
    } else {
        entry.flags.indicator_type = menus.signs.diamond;
        entry.flags.indicator_on = window.flags.focused;
    }
}

/// Something has happened to the window. `renamed` is for the title and the mark.
pub fn UpdateSwitchMenu(screen: *screens.Screen, window: *windows.Window, action: c_int) void {
    const menu: *menus.Menu = screen.switch_menu orelse return;
    if (action == news.added) {
        if (window.flags.internal_window or common.hasAttribute(window, "skip_window_list") or isGnustepMenu(window)) return;
        add(menu, screen, window);
        sizeChanged(menu);
    } else if (indexOf(menu, window)) |index| switch (action) {
        news.removed => {
            menus.wMenuRemoveItem(menu, @intCast(index));
            sizeChanged(menu);
        },
        news.renamed => {
            const entry: *menus.Entry = menu.entries[index];
            common.free(entry.text);
            entry.text = titleOf(screen, window, c.MAX_MENU_TEXT_LENGTH);
            writeRightText(entry, screen, window);
            sizeChanged(menu);
        },
        news.moved => {
            move(menu, index, screen, window);
            sizeChanged(menu);
        },
        news.changed => showState(menu.entries[index], window),
        else => {},
    };
    menupaint.wMenuPaint(menu);
}

fn sizeChanged(menu: *menus.Menu) void {
    menupaint.wMenuRealize(menu);
    common.keepMenuReachable(menu);
}

/// Opens the menu, or closes it if it is open. The middle of its title is at x and y. If the
/// user has torn it off, a second one opens. With the keyboard it opens in the middle of the
/// screen, if that is where x and y are.
pub fn OpenSwitchMenu(screen: *screens.Screen, x: c_int, y: c_int, keyboard: c_int) void {
    const at_center = keyboard != 0 and x == @divTrunc(screen.scr_width, 2) and y == @divTrunc(screen.scr_height, 2);
    if (@as(?*menus.Menu, screen.switch_menu)) |menu| {
        const core = menu.frame.*.core;
        const left = x - @divTrunc(cast(c_int, core.*.width), 2);
        if (!menu.flags.mapped) {
            menus.wMenuMapAt(menu, left, if (at_center) y - @divTrunc(cast(c_int, core.*.height), 2) else y, keyboard);
        } else if (!menu.flags.buttoned) {
            menus.wMenuUnmap(menu);
        } else {
            stacking.wRaiseFrame(core);
            if (keyboard != 0) menus.wMenuMapAt(menu, 0, 0, c.True) else menus.wMenuMapAt(menu.brother, left, y, c.False);
        }
        return;
    }

    const menu: *menus.Menu = menus.wMenuCreate(screen, common.tr("Windows"), c.True);
    screen.switch_menu = menu;
    var next: ?*windows.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) UpdateSwitchMenu(screen, window, news.added);
    if (!menu.flags.realized) menupaint.wMenuRealize(menu);

    if (keyboard != 0 and x == 0 and y == 0) return menus.wMenuMapAt(menu, 0, 0, keyboard);
    const core = menu.frame.*.core;
    menus.wMenuMapAt(menu, x - @divTrunc(cast(c_int, core.*.width), 2), if (at_center) y - @divTrunc(cast(c_int, core.*.height), 2) else y, keyboard);
}

/// Something that happens to windows.
fn updates(comptime action: c_int) fn (*windows.Window) void {
    return struct {
        fn observe(window: *windows.Window) void {
            UpdateSwitchMenu(window.screen_ptr, window, action);
        }
    }.observe;
}

fn stateChanged(change: notifications.StateChange) void {
    const window = change.window;
    UpdateSwitchMenu(window.screen_ptr, window, if (change.is_omnipresent) news.moved else news.changed);
}

fn workspaceRenamed(name: notifications.WorkspaceName) void {
    const screen = name.screen;
    const menu: *menus.Menu = screen.switch_menu orelse return;
    for (0..@intCast(menu.entry_no)) |i| {
        const window = windowOf(menu.entries[i]);
        if (window.frame.*.workspace != name.workspace or isOmnipresent(window)) continue;
        writeRightText(menu.entries[i], screen, window);
        menu.flags.realized = false;
    }
    if (!menu.flags.realized) menupaint.wMenuRealize(menu);
}

pub fn InitializeSwitchMenu() void {
    const once = struct {
        var done = false;
    };
    if (once.done) return;
    once.done = true;
    const observe = notifications.observeForever;
    observe(&notifications.managed, updates(news.added));
    observe(&notifications.unmanaged, updates(news.removed));
    observe(&notifications.changed_workspace, updates(news.moved));
    observe(&notifications.changed_focus, updates(news.changed));
    observe(&notifications.changed_name, updates(news.renamed));
    observe(&notifications.changed_state, stateChanged);
    observe(&notifications.workspace_renamed, workspaceRenamed);
}
