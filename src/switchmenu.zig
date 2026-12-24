//! The menu with all windows. It is opened alone, or it is a submenu of the root menu. It
//! exists from then on and follows what happens to the windows.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;

/// With the shortcut of the mark and the name of the workspace.
const longest_right_text = c.MAX_WORKSPACENAME_WIDTH + c.MAX_SHORTCUT_LENGTH + 16;

/// For wMenuInsertCallback().
const at_end = -1;

fn isOmnipresent(window: *const c.WWindow) bool {
    return window.flags.omnipresent or common.hasAttribute(window, "omnipresent");
}

fn isGnustepMenu(window: *const c.WWindow) bool {
    const attributes = window.wm_gnustep_attr orelse return false;
    return attributes.*.flags & c.GSWindowLevelAttr != 0 and
        (attributes.*.window_level == c.WMMainMenuWindowLevel or attributes.*.window_level == c.WMSubmenuWindowLevel);
}

fn windowOf(entry: *const c.WMenuEntry) *c.WWindow {
    return @ptrCast(@alignCast(entry.clientdata));
}

fn indexOf(menu: *const c.WMenu, window: *const c.WWindow) ?usize {
    for (0..@intCast(menu.entry_no)) |i| {
        if (menu.entries[i].*.clientdata == @as(?*const anyopaque, window)) return i;
    }
    return null;
}

/// The windows are sorted by workspace, a new one comes before the others of its workspace.
/// Those that are on all workspaces are at the end. The entry of the window itself does not
/// count, it is about to be removed.
fn placeFor(menu: *const c.WMenu, window: *const c.WWindow) c_int {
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

fn iconFor(screen: *c.WScreen, window: *c.WWindow) ?*c.WPixmap {
    const size = @max(cast(c_int, c.WMFontHeight(screen.menu_entry_font)) + 2, 12);
    const image = c.wIconValidateIconSize(findImage(screen, window, size) orelse return null, size) orelse return null;
    const pixmap = gpa.create(c.WPixmap) catch common.oom();
    pixmap.* = std.mem.zeroInit(c.WPixmap, .{ .picture = image, .width = image.*.width, .height = image.*.height });
    return pixmap;
}

/// The icon of the program if it has one, else that of the window.
fn findImage(screen: *c.WScreen, window: *c.WWindow, size: c_int) ?*c.RImage {
    if (@as(?*c.WApplication, c.wApplicationOf(window.main_window))) |application| {
        if (application.app_icon) |app_icon| if (app_icon.*.icon) |icon| {
            if (icon.*.file_image) |image| return c.RRetainImage(image);
        };
    }
    if (!common.hasAttribute(window, "always_user_icon")) {
        if (window.net_icon_image) |image| return c.RRetainImage(image);
    }
    return c.get_icon_image(screen, window.wm_instance, window.wm_class, size);
}

/// The title as it fits. No more than `limit` bytes are measured, with the zero at the end.
fn titleOf(screen: *c.WScreen, window: *const c.WWindow, comptime limit: usize) [*:0]u8 {
    var buffer: [limit]u8 = undefined;
    _ = c.wstrlcpy(&buffer, if (window.frame.*.title) |title| title else c.DEF_WINDOW_TITLE, limit);
    return c.ShrinkString(screen.menu_entry_font, &buffer, c.MAX_WINDOWLIST_WIDTH);
}

/// The mark of the window and its workspace.
fn writeRightText(entry: *c.WMenuEntry, screen: *const c.WScreen, window: *const c.WWindow) void {
    const mark: ?[*:0]u8 = if (window.mark_key_label) |label| c.GetShortcutString(label) else null;
    defer c.wfree(mark);
    const workspace: [*c]const u8 = if (isOmnipresent(window)) "*" else screen.workspaces[@intCast(window.frame.*.workspace)].*.name;
    if (mark) |label| {
        _ = c.snprintf(entry.rtext, longest_right_text, "[%s] [%s]", label, workspace);
    } else {
        _ = c.snprintf(entry.rtext, longest_right_text, "[%s]", workspace);
    }
}

fn setIndicator(entry: *c.WMenuEntry, kind: u8) void {
    entry.flags.indicator_type = kind;
    entry.flags.indicator_on = true;
}

fn windowChosen(_: [*c]c.WMenu, entry: [*c]c.WMenuEntry) callconv(.c) void {
    c.wWindowSingleFocus(windowOf(entry));
}

fn add(menu: *c.WMenu, screen: *c.WScreen, window: *c.WWindow) void {
    const title = titleOf(screen, window, c.MAX_MENU_TEXT_LENGTH + 6);
    const entry: *c.WMenuEntry = c.wMenuInsertCallback(menu, placeFor(menu, window), title, windowChosen, window);
    c.wfree(title);
    entry.icon = iconFor(screen, window);
    entry.rtext = @ptrCast(c.wmalloc(longest_right_text));
    writeRightText(entry, screen, window);
    entry.flags.indicator = true;
    if (window.flags.hidden) {
        setIndicator(entry, c.MI_HIDDEN);
    } else if (window.flags.miniaturized) {
        setIndicator(entry, c.MI_MINIWINDOW);
    } else if (window.flags.focused) {
        setIndicator(entry, c.MI_DIAMOND);
    } else if (window.flags.shaded) {
        setIndicator(entry, c.MI_SHADED);
    }
}

/// To another place, because the workspace of the window has changed.
fn move(menu: *c.WMenu, index: usize, screen: *c.WScreen, window: *c.WWindow) void {
    const entry: *c.WMenuEntry = menu.entries[index];
    writeRightText(entry, screen, window);
    const old = entry.*;
    // They are not destroyed with the entry
    entry.text = null;
    entry.rtext = null;
    entry.icon = null;
    const place = placeFor(menu, window);
    c.wMenuRemoveItem(menu, @intCast(index));

    const new: *c.WMenuEntry = c.wMenuInsertCallback(menu, place, old.text, windowChosen, window);
    c.wfree(old.text);
    new.rtext = old.rtext;
    new.icon = old.icon;
    new.flags.indicator = true;
    new.flags.indicator_type = old.flags.indicator_type;
    new.flags.indicator_on = old.flags.indicator_on;
}

fn showState(entry: *c.WMenuEntry, window: *const c.WWindow) void {
    if (window.flags.hidden) {
        setIndicator(entry, c.MI_HIDDEN);
    } else if (window.flags.miniaturized) {
        setIndicator(entry, c.MI_MINIWINDOW);
    } else if (window.flags.shaded and !window.flags.focused) {
        setIndicator(entry, c.MI_SHADED);
    } else {
        entry.flags.indicator_type = c.MI_DIAMOND;
        entry.flags.indicator_on = window.flags.focused;
    }
}

/// Something has happened to the window. ACTION_CHANGE is for the title and the mark.
export fn UpdateSwitchMenu(screen: *c.WScreen, window: *c.WWindow, action: c_int) void {
    const menu: *c.WMenu = screen.switch_menu orelse return;
    if (action == c.ACTION_ADD) {
        if (window.flags.internal_window or common.hasAttribute(window, "skip_window_list") or isGnustepMenu(window)) return;
        add(menu, screen, window);
        sizeChanged(menu);
    } else if (indexOf(menu, window)) |index| switch (action) {
        c.ACTION_REMOVE => {
            c.wMenuRemoveItem(menu, @intCast(index));
            sizeChanged(menu);
        },
        c.ACTION_CHANGE => {
            const entry: *c.WMenuEntry = menu.entries[index];
            c.wfree(entry.text);
            entry.text = titleOf(screen, window, c.MAX_MENU_TEXT_LENGTH);
            writeRightText(entry, screen, window);
            sizeChanged(menu);
        },
        c.ACTION_CHANGE_WORKSPACE => {
            move(menu, index, screen, window);
            sizeChanged(menu);
        },
        c.ACTION_CHANGE_STATE => showState(menu.entries[index], window),
        else => {},
    };
    c.wMenuPaint(menu);
}

fn sizeChanged(menu: *c.WMenu) void {
    c.wMenuRealize(menu);
    // A narrower menu may be out of reach on the left
    const leftmost = menu.frame.*.top_width + 5 - cast(c_int, menu.frame.*.core.*.width);
    if (menu.frame_x < leftmost) c.wMenuMove(menu, leftmost, menu.frame_y, c.False);
}

/// Opens the menu, or closes it if it is open. The middle of its title is at x and y. If the
/// user has torn it off, a second one opens. With the keyboard it opens in the middle of the
/// screen, if that is where x and y are.
export fn OpenSwitchMenu(screen: *c.WScreen, x: c_int, y: c_int, keyboard: c_int) void {
    const at_center = keyboard != 0 and x == @divTrunc(screen.scr_width, 2) and y == @divTrunc(screen.scr_height, 2);
    if (@as(?*c.WMenu, screen.switch_menu)) |menu| {
        const core = menu.frame.*.core;
        const left = x - @divTrunc(cast(c_int, core.*.width), 2);
        if (!menu.flags.mapped) {
            c.wMenuMapAt(menu, left, if (at_center) y - @divTrunc(cast(c_int, core.*.height), 2) else y, keyboard);
        } else if (!menu.flags.buttoned) {
            c.wMenuUnmap(menu);
        } else {
            c.wRaiseFrame(core);
            if (keyboard != 0) c.wMenuMapAt(menu, 0, 0, c.True) else c.wMenuMapAt(menu.brother, left, y, c.False);
        }
        return;
    }

    const menu: *c.WMenu = c.wMenuCreate(screen, common.tr("Windows"), c.True);
    screen.switch_menu = menu;
    var next: ?*c.WWindow = screen.focused_window;
    while (next) |window| : (next = window.prev) UpdateSwitchMenu(screen, window, c.ACTION_ADD);
    if (!menu.flags.realized) c.wMenuRealize(menu);

    if (keyboard != 0 and x == 0 and y == 0) return c.wMenuMapAt(menu, 0, 0, keyboard);
    const core = menu.frame.*.core;
    c.wMenuMapAt(menu, x - @divTrunc(cast(c_int, core.*.width), 2), if (at_center) y - @divTrunc(cast(c_int, core.*.height), 2) else y, keyboard);
}

const Notification = ?*c.WMNotification;

/// Observes something that happens to windows.
fn updates(comptime action: c_int) c.WMNotificationObserverAction {
    return struct {
        fn observe(_: ?*anyopaque, notification: Notification) callconv(.c) void {
            const window: *c.WWindow = @ptrCast(@alignCast(c.WMGetNotificationObject(notification) orelse return));
            UpdateSwitchMenu(window.screen_ptr, window, action);
        }
    }.observe;
}

fn stateChanged(_: ?*anyopaque, notification: Notification) callconv(.c) void {
    const window: *c.WWindow = @ptrCast(@alignCast(c.WMGetNotificationObject(notification) orelse return));
    const what: [*:0]const u8 = @ptrCast(c.WMGetNotificationClientData(notification));
    const moves = std.mem.orderZ(u8, what, "omnipresent") == .eq;
    UpdateSwitchMenu(window.screen_ptr, window, if (moves) c.ACTION_CHANGE_WORKSPACE else c.ACTION_CHANGE_STATE);
}

fn workspaceRenamed(_: ?*anyopaque, notification: Notification) callconv(.c) void {
    const screen: *c.WScreen = @ptrCast(@alignCast(c.WMGetNotificationObject(notification)));
    const workspace = @intFromPtr(c.WMGetNotificationClientData(notification));
    const menu: *c.WMenu = screen.switch_menu orelse return;
    for (0..@intCast(menu.entry_no)) |i| {
        const window = windowOf(menu.entries[i]);
        if (window.frame.*.workspace != workspace or isOmnipresent(window)) continue;
        writeRightText(menu.entries[i], screen, window);
        menu.flags.realized = false;
    }
    if (!menu.flags.realized) c.wMenuRealize(menu);
}

export fn InitializeSwitchMenu() void {
    const once = struct {
        var done = false;
    };
    if (once.done) return;
    once.done = true;
    c.WMAddNotificationObserver(updates(c.ACTION_ADD), null, c.WMNManaged, null);
    c.WMAddNotificationObserver(updates(c.ACTION_REMOVE), null, c.WMNUnmanaged, null);
    c.WMAddNotificationObserver(updates(c.ACTION_CHANGE_WORKSPACE), null, c.WMNChangedWorkspace, null);
    c.WMAddNotificationObserver(updates(c.ACTION_CHANGE_STATE), null, c.WMNChangedFocus, null);
    c.WMAddNotificationObserver(updates(c.ACTION_CHANGE), null, c.WMNChangedName, null);
    c.WMAddNotificationObserver(stateChanged, null, c.WMNChangedState, null);
    c.WMAddNotificationObserver(workspaceRenamed, null, c.WMNWorkspaceNameChanged, null);
}
