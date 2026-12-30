//! The shortcuts among the settings: what is pressed for what.

const std = @import("std");
const common = @import("common.zig");
const global = @import("global.zig");
const input = @import("x11/input.zig");
const keybindings = @import("keybindings.zig");
const keyboard = @import("x11/keyboard.zig");
const keys = @import("keys.zig");
const keytree = @import("keytree.zig");
const rootmenu = @import("rootmenu.zig");
const screens = @import("screen.zig");
const setting = @import("setting.zig");
const shortcuts = @import("shortcuts.zig");
const windows = @import("window.zig");
const tr = common.tr;
const c = common.c;
const gpa = common.gpa;
const Context = setting.Context;
const Refresh = setting.Refresh;
const Plist = @import("base").proplist.PropList;

const longest = keybindings.text_size - 1;

/// Several keys, one after the other, have spaces between them. What is longer than `longest` is cut.
pub fn read(context: Context, value: *Plist) ?keybindings.Shortcut {
    const string = context.text(value, "Key spec");
    if (std.ascii.eqlIgnoreCase(string, "NONE")) return single(0, 0);

    var modifiers: [longest]c_uint = undefined;
    var codes: [longest]c.KeyCode = undefined;
    var count: usize = 0;
    var names = std.mem.tokenizeScalar(u8, string[0..@min(string.len, longest)], ' ');
    while (names.next()) |name| : (count += 1) {
        modifiers[count], codes[count] = parse(context, name) orelse return null;
    }
    if (count == 0) return single(0, 0);
    var shortcut = single(modifiers[0], codes[0]);
    if (count == 1) return shortcut;
    shortcut.chain_length = @intCast(count);
    shortcut.chain_modifiers = (gpa.dupe(c_uint, modifiers[1..count]) catch common.oom()).ptr;
    shortcut.chain_keycodes = (gpa.dupe(c.KeyCode, codes[1..count]) catch common.oom()).ptr;
    return shortcut;
}

fn single(modifiers: c_uint, code: c.KeyCode) keybindings.Shortcut {
    return .{ .modifier = modifiers, .keycode = code, .chain_length = 1, .chain_modifiers = null, .chain_keycodes = null };
}

/// The key is what comes after the last plus.
fn parse(context: Context, name: []const u8) ?struct { c_uint, c.KeyCode } {
    const key = context.setting.key.ptr;
    var whole: [longest:0]u8 = undefined;
    @memcpy(whole[0..name.len], name);
    whole[name.len] = 0;
    var parts = whole;
    var rest: [:0]u8 = parts[0..name.len :0];

    var modifiers: c_uint = 0;
    while (std.mem.findScalar(u8, rest, '+')) |end| {
        rest[end] = 0;
        modifiers |= @bitCast(setting.modifierNamed(rest.ptr) orelse {
            common.warning(@src(), tr("%s: invalid key modifier \"%s\""), .{ key, rest.ptr });
            return null;
        });
        rest = rest[end + 1 ..];
    }

    const symbol = keyboard.wKeysymNamed(rest.ptr);
    if (symbol == c.NoSymbol) {
        common.warning(@src(), tr("%s: invalid kbd shortcut specification \"%s\""), .{ key, &whole });
        return null;
    }
    const code = keyboard.wKeycodeOf(symbol);
    if (code == 0) {
        common.warning(@src(), tr("%s: invalid key in shortcut \"%s\""), .{ key, &whole });
        return null;
    }
    return .{ modifiers, code };
}

/// The chain belongs to the bindings from now on.
pub fn use(screen: *screens.Screen, number: usize, shortcut: keybindings.Shortcut) Refresh {
    const place = &keybindings.bindings[number];
    shortcuts.wShortKeyFree(place);
    place.* = shortcut;

    var next: ?*windows.Window = screen.focused_window;
    while (next) |w| : (next = w.prev) {
        input.wUngrabKeys(w.frame.*.core.*.window);
        if (!common.hasAttribute(w, "no_bind_keys")) windows.wWindowSetKeyGrabs(w);
    }

    // The menus of the workspaces show these
    return .{ .workspace_menu = switch (number) {
        keybindings.workspace1...keybindings.workspace10, keybindings.last_workspace => true,
        keybindings.move_workspace1...keybindings.move_workspace10 => true,
        else => false,
    } };
}

pub fn isBound(number: usize, shortcut: keybindings.Shortcut) bool {
    const old = keybindings.bindings[number];
    if (old.modifier != shortcut.modifier or old.keycode != shortcut.keycode) return false;
    if (old.chain_length != shortcut.chain_length) return false;
    if (shortcut.chain_length <= 1) return true;
    const count: usize = @intCast(shortcut.chain_length - 1);
    return std.mem.eql(c_uint, old.chain_modifiers[0..count], shortcut.chain_modifiers[0..count]) and
        std.mem.eql(c.KeyCode, old.chain_keycodes[0..count], shortcut.chain_keycodes[0..count]);
}

/// Builds the tree of all keys again, also with those of the root menu.
pub fn rebuildTree() void {
    // It points into the tree
    keys.wCancelKeyChain();
    keytree.wKeyTreeDestroy(keytree.tree);
    keytree.tree = null;
    global.shortcut.tree_version +%= 1;

    for (&keybindings.bindings, 0..) |shortcut, number| {
        // It only has a meaning after the first key of a chain
        if (number == keybindings.keychain_cancel or shortcut.keycode == 0) continue;
        var modifiers: [longest]c_uint = undefined;
        var codes: [longest]c.KeyCode = undefined;
        const count: usize = @intCast(@max(1, shortcut.chain_length));
        modifiers[0] = shortcut.modifier;
        codes[0] = shortcut.keycode;
        if (count > 1) {
            @memcpy(modifiers[1..count], shortcut.chain_modifiers[0 .. count - 1]);
            @memcpy(codes[1..count], shortcut.chain_keycodes[0 .. count - 1]);
        }
        const leaf = keytree.wKeyTreeInsert(&keytree.tree, &modifiers, &codes, @intCast(count)).?;
        keytree.wKeyNodeAddAction(leaf, .command).u.wkbd_idx = @intCast(number);
    }
    rootmenu.wRootMenuInsertIntoTree();
}
