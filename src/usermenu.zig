//! Menus of the user for programs. The menu for the program with the instance "xterm" and the
//! class "XTerm" is in UserMenus/xterm.XTerm.menu in the configuration:
//!
//!     (
//!       "Title",
//!       ("Command 1", SHORTCUT, "Control+c"),
//!       ("Command 2", SHORTCUT, "Control+s", ("instance", "other instance")),
//!       ("Command 3", SHORTCUT, ("Control+a", "x")),
//!       (
//!         "Submenu",
//!         ("Command 4", SHORTCUT, "F5")
//!       )
//!     )
//!
//! A command types the shortcut, or several of them, in the window that has the focus. It is
//! only enabled for windows with one of the instances, if there is a list of them. The menu
//! shows the shortcut unless it is in a list. The file may also be JSON.

const std = @import("std");
const common = @import("common.zig");
const shortcuts = @import("shortcuts.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;

const Key = struct {
    code: c.KeyCode,
    modifiers: c_uint = 0,

    fn parse(text: [*:0]const u8) ?Key {
        var buffer: [c.MAX_SHORTCUT_LENGTH]u8 = undefined;
        _ = c.wstrlcpy(&buffer, text, buffer.len);
        var modifiers: c_uint = 0;
        var name: [*:0]u8 = @ptrCast(&buffer);
        while (std.mem.findScalar(u8, std.mem.span(name), '+')) |plus| {
            name[plus] = 0;
            const modifier = c.wModifierNamed(name);
            if (modifier < 0) break;
            modifiers |= @intCast(modifier);
            name += plus + 1;
        }
        const symbol = c.wKeysymNamed(name);
        if (symbol == c.NoSymbol) return null;
        const code = c.wKeycodeOf(symbol);
        return if (code == 0) null else .{ .code = code, .modifiers = modifiers };
    }
};

const Command = struct {
    screen: *c.WScreen,
    keys: []const Key,

    /// Null if there is no key that we know.
    fn create(screen: *c.WScreen, shortcut: ?*c.WMPropList) ?*Command {
        var keys: std.ArrayList(Key) = .empty;
        if (textOf(shortcut)) |text| {
            if (Key.parse(text)) |key| keys.append(gpa, key) catch common.oom();
        } else if (c.WMIsPLArray(shortcut) != 0) {
            for (0..@intCast(c.WMGetPropListItemCount(shortcut))) |i| {
                const text = textOf(c.WMGetFromPLArray(shortcut, @intCast(i))) orelse continue;
                if (Key.parse(text)) |key| keys.append(gpa, key) catch common.oom();
            }
        } else return null;
        if (keys.items.len == 0) return null;
        const command = gpa.create(Command) catch common.oom();
        command.* = .{ .screen = screen, .keys = keys.toOwnedSlice(gpa) catch common.oom() };
        return command;
    }

    fn destroy(data: ?*anyopaque) callconv(.c) void {
        const command: *Command = @ptrCast(@alignCast(data));
        gpa.free(command.keys);
        gpa.destroy(command);
    }

    fn chosen(_: [*c]c.WMenu, entry: [*c]c.WMenuEntry) callconv(.c) void {
        const command: *const Command = @ptrCast(@alignCast(entry.*.clientdata));
        const window = command.screen.focused_window.*.client_win;
        for (command.keys) |key| c.wSendKey(window, key.code, key.modifiers);
    }
};

fn textOf(item: ?*c.WMPropList) ?[*:0]const u8 {
    return if (c.WMIsPLString(item) != 0) c.WMGetFromPLString(item) else null;
}

fn createMenu(screen: *c.WScreen, description: ?*c.WMPropList) ?*c.WMenu {
    const title = textOf(c.WMGetFromPLArray(description orelse return null, 0)) orelse return null;
    const menu: *c.WMenu = c.wMenuCreateForApp(screen, title, c.True) orelse return null;

    for (1..@intCast(c.WMGetPropListItemCount(description))) |i| {
        const number: c_int = @intCast(i);
        const item = c.WMGetFromPLArray(description, number);
        const second = c.WMGetFromPLArray(item, 1);
        if (c.WMIsPLArray(second) != 0) {
            const submenu = createMenu(screen, item) orelse {
                common.warning(@src(), tr("menu \"%s\" of the user: the submenu in entry %d has no title"), .{ title, number });
                continue;
            };
            c.wMenuEntrySetCascade(menu, c.wMenuInsertCallback(menu, -1, submenu.frame.*.title, null, null), submenu);
            continue;
        }
        const text = textOf(c.WMGetFromPLArray(item, 0));
        const kind = textOf(second);
        if (text == null or kind == null or !std.mem.eql(u8, std.mem.span(kind.?), "SHORTCUT")) {
            common.warning(@src(), tr("menu \"%s\" of the user: entry %d is not a title and SHORTCUT"), .{ title, number });
            continue;
        }
        const shortcut = c.WMGetFromPLArray(item, 2);
        const command = Command.create(screen, shortcut) orelse {
            common.warning(@src(), tr("menu \"%s\" of the user: entry %d has no key that is known"), .{ title, number });
            continue;
        };

        const entry: *c.WMenuEntry = c.wMenuInsertCallback(menu, -1, text, Command.chosen, command);
        entry.free_cdata = Command.destroy;
        if (textOf(shortcut)) |shown| entry.rtext = shortcuts.show(shown);
        const instances = c.WMGetFromPLArray(item, 3);
        if (c.WMIsPLArray(instances) != 0 and c.WMGetPropListItemCount(instances) > 0)
            entry.instances = c.WMRetainPropList(instances);
    }
    return menu;
}

/// NULL if there is none for this program.
export fn wUserMenuGet(screen: *c.WScreen, maybe: ?*c.WWindow) ?*c.WMenu {
    const window = maybe orelse return null;
    if (window.wm_instance == null or window.wm_class == null) return null;
    const name = std.fmt.allocPrintSentinel(gpa, "{s}.{s}.menu", .{ window.wm_instance, window.wm_class }, 0) catch common.oom();
    defer gpa.free(name);
    const path = c.wfindfile(c.DEF_USER_MENU_PATHS, name) orelse return null;
    defer c.wfree(path);
    const description = c.WMReadPropListFromFile(path) orelse return null;
    defer c.WMReleasePropList(description);
    return createMenu(screen, description);
}

/// The window got the focus: enables the commands that are for it.
export fn wUserMenuRefreshInstances(maybe: ?*c.WMenu, window: *c.WWindow) void {
    const menu = maybe orelse return;
    var changed = false;
    for (0..@intCast(menu.entry_no)) |i| {
        const entry: *c.WMenuEntry = menu.entries[i];
        const instances = entry.instances orelse continue;
        const enabled = contains(instances, window.wm_instance);
        if (enabled != entry.flags.enabled) changed = true;
        entry.flags.enabled = enabled;
    }
    for (0..@intCast(menu.cascade_no)) |i| {
        const submenu: *c.WMenu = menu.cascades[i];
        wUserMenuRefreshInstances(if (submenu.flags.brother) submenu.brother else submenu, window);
    }
    if (changed) c.wMenuPaint(menu);
}

fn contains(list: *c.WMPropList, wanted: [*:0]const u8) bool {
    for (0..@intCast(c.WMGetPropListItemCount(list))) |i| {
        const text = textOf(c.WMGetFromPLArray(list, @intCast(i))) orelse continue;
        if (std.mem.orderZ(u8, text, wanted) == .eq) return true;
    }
    return false;
}
