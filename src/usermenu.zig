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
const input = @import("x11/input.zig");
const keybindings = @import("keybindings.zig");
const keyboard = @import("x11/keyboard.zig");
const menupaint = @import("menupaint.zig");
const menus = @import("menu.zig");
const files = @import("base").files;
const plist = @import("plist.zig");
const screens = @import("screen.zig");
const proplist = @import("base").proplist;
const shortcuts = @import("shortcuts.zig");
const windows = @import("window.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const tr = common.tr;
const PropList = proplist.PropList;

const Key = struct {
    code: c.KeyCode,
    modifiers: c_uint = 0,

    fn parse(text: [*:0]const u8) ?Key {
        var buffer: [keybindings.text_size]u8 = undefined;
        var modifiers: c_uint = 0;
        var name: [*:0]u8 = common.cut(&buffer, std.mem.span(text));
        while (std.mem.findScalar(u8, std.mem.span(name), '+')) |plus| {
            name[plus] = 0;
            const modifier = keyboard.wModifierNamed(name);
            if (modifier < 0) break;
            modifiers |= @intCast(modifier);
            name += plus + 1;
        }
        const symbol = keyboard.wKeysymNamed(name);
        if (symbol == c.NoSymbol) return null;
        const code = keyboard.wKeycodeOf(symbol);
        return if (code == 0) null else .{ .code = code, .modifiers = modifiers };
    }
};

const Command = struct {
    screen: *screens.Screen,
    keys: []const Key,

    /// Null if there is no key that we know.
    fn create(screen: *screens.Screen, shortcut: *const PropList) ?*Command {
        var keys: std.ArrayList(Key) = .empty;
        if (shortcut.text()) |text| {
            if (Key.parse(text)) |key| keys.append(gpa, key) catch common.oom();
        } else for (shortcut.items() orelse return null) |item| {
            const text = item.text() orelse continue;
            if (Key.parse(text)) |key| keys.append(gpa, key) catch common.oom();
        }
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

    fn chosen(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
        const command: *const Command = @ptrCast(@alignCast(entry.*.clientdata));
        const window = command.screen.focused_window.*.client_win;
        for (command.keys) |key| input.wSendKey(window, key.code, key.modifiers);
    }
};

fn itemAt(array: *const PropList, index: usize) ?*PropList {
    const items = array.items() orelse return null;
    return if (index < items.len) items[index] else null;
}

fn createMenu(screen: *screens.Screen, description: *const PropList) ?*menus.Menu {
    const title = description.textAt(0) orelse return null;
    const menu: *menus.Menu = menus.wMenuCreateForApp(screen, title, c.True);

    for (description.items().?[1..], 1..) |item, i| {
        const number = cast(c_int, i);
        const second = itemAt(item, 1);
        if (second != null and second.?.items() != null) {
            const submenu = createMenu(screen, item) orelse {
                common.warning(@src(), tr("menu \"%s\" of the user: the submenu in entry %d has no title"), .{ title.ptr, number });
                continue;
            };
            menus.wMenuEntrySetCascade(menu, menus.wMenuInsertCallback(menu, -1, submenu.frame.*.title, null, null), submenu);
            continue;
        }
        const text = item.textAt(0);
        const kind = item.textAt(1);
        if (text == null or kind == null or !std.mem.eql(u8, kind.?, "SHORTCUT")) {
            common.warning(@src(), tr("menu \"%s\" of the user: entry %d is not a title and SHORTCUT"), .{ title.ptr, number });
            continue;
        }
        const shortcut = itemAt(item, 2);
        const command = (if (shortcut) |keys| Command.create(screen, keys) else null) orelse {
            common.warning(@src(), tr("menu \"%s\" of the user: entry %d has no key that is known"), .{ title.ptr, number });
            continue;
        };

        const entry: *menus.Entry = menus.wMenuInsertCallback(menu, -1, text.?, Command.chosen, command);
        entry.free_cdata = Command.destroy;
        if (shortcut.?.text()) |shown| entry.rtext = shortcuts.show(shown);
        if (itemAt(item, 3)) |instances| if (instances.items()) |list| {
            if (list.len > 0) entry.instances = plist.forC(instances.retain());
        };
    }
    return menu;
}

/// NULL if there is none for this program.
pub fn wUserMenuGet(screen: *screens.Screen, maybe: ?*windows.Window) ?*menus.Menu {
    const window = maybe orelse return null;
    if (window.wm_instance == null or window.wm_class == null) return null;
    const name = std.fmt.allocPrintSentinel(gpa, "{s}.{s}.menu", .{ window.wm_instance, window.wm_class }, 0) catch common.oom();
    defer gpa.free(name);
    const path = files.find(c.DEF_USER_MENU_PATHS, name) orelse return null;
    defer gpa.free(path);
    const description = proplist.readFile(path) orelse return null;
    defer description.release();
    return createMenu(screen, description);
}

/// The window got the focus: enables the commands that are for it.
pub fn wUserMenuRefreshInstances(maybe: ?*menus.Menu, window: *windows.Window) void {
    const menu = maybe orelse return;
    var changed = false;
    for (0..@intCast(menu.entry_no)) |i| {
        const entry: *menus.Entry = menu.entries[i];
        const instances = plist.of(entry.instances) orelse continue;
        const enabled = contains(instances, window.wm_instance);
        if (enabled != entry.flags.enabled) changed = true;
        entry.flags.enabled = enabled;
    }
    for (0..@intCast(menu.cascade_no)) |i| {
        const submenu: *menus.Menu = menu.cascades[i];
        wUserMenuRefreshInstances(if (submenu.flags.brother) submenu.brother else submenu, window);
    }
    if (changed) menupaint.wMenuPaint(menu);
}

fn contains(list: *const PropList, wanted: [*:0]const u8) bool {
    for (list.items().?) |item| {
        const text = item.text() orelse continue;
        if (std.mem.orderZ(u8, text, wanted) == .eq) return true;
    }
    return false;
}
