//! How the keys of a shortcut are shown and written.

const std = @import("std");
const common = @import("common.zig");
const keybindings = @import("keybindings.zig");
const keyboard = @import("x11/keyboard.zig");
const c = common.c;
const gpa = common.gpa;
const span = std.mem.span;

/// The same as in the configuration, such as "Mod1+Shift+Tab". It is null if the key
/// has no name.
pub fn canonical(modifiers: c_uint, symbol: c.KeySym, buffer: []u8) ?[:0]const u8 {
    const key = keyboard.wKeysymName(symbol) orelse return null;
    buffer[0] = 0;
    for ([_]struct { c_uint, [*:0]const u8 }{
        .{ c.ShiftMask, "Shift+" },
        .{ c.ControlMask, "Control+" },
        .{ c.Mod1Mask, "Mod1+" },
        .{ c.Mod2Mask, "Mod2+" },
        .{ c.Mod3Mask, "Mod3+" },
        .{ c.Mod4Mask, "Mod4+" },
        .{ c.Mod5Mask, "Mod5+" },
    }) |modifier| {
        if (modifiers & modifier[0] != 0) append(buffer, modifier[1]);
    }
    append(buffer, key);
    return span(@as([*:0]const u8, @ptrCast(buffer)));
}

/// As much as fits.
fn append(buffer: []u8, text: [*:0]const u8) void {
    const start = std.mem.findScalar(u8, buffer, 0).?;
    _ = common.cut(buffer[start..], span(text));
}

/// For menus: the user may have chosen other labels for the modifiers. For free(), or null
/// if there is nothing to show.
pub fn show(shortcut: [*:0]const u8) ?[*:0]u8 {
    const copy = gpa.dupeSentinel(u8, span(shortcut), 0) catch common.oom();
    defer gpa.free(copy);
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);

    var rest: [:0]u8 = copy;
    while (std.mem.findScalar(u8, rest, '+')) |end| {
        rest[end] = 0;
        const name = rest[0..end :0];
        const modifier = keyboard.wModifierNamed(name);
        if (modifier < 0) return common.copyText("bug");
        const label: ?[*:0]const u8 = keyboard.wModifierLabel(modifier);
        text.appendSlice(gpa, span(label orelse name.ptr)) catch common.oom();
        rest = rest[end + 1 ..];
    }
    text.appendSlice(gpa, rest) catch common.oom();
    if (text.items.len == 0) return null;
    return (text.toOwnedSliceSentinel(gpa, 0) catch common.oom()).ptr;
}

/// With all keys of a chain. For free(), or null if there is no such key.
pub fn showKey(key: keybindings.Shortcut) ?[*:0]u8 {
    var result = showOne(key.modifier, key.keycode) orelse return null;
    var i: usize = 0;
    while (i + 1 < key.chain_length) : (i += 1) {
        if (key.chain_keycodes[i] == 0) break;
        const next = showOne(key.chain_modifiers[i], key.chain_keycodes[i]) orelse break;
        defer common.free(next);
        const before = result;
        defer common.free(before);
        result = (std.fmt.allocPrintSentinel(gpa, "{s} {s}", .{ before, next }, 0) catch common.oom()).ptr;
    }
    return result;
}

fn showOne(modifiers: c_uint, key: c.KeyCode) ?[*:0]u8 {
    var buffer: [keybindings.text_size]u8 = undefined;
    return show(canonical(modifiers, keyboard.wKeysymOf(key), &buffer) orelse return null);
}

pub fn wShortKeyFree(maybe: ?*keybindings.Shortcut) void {
    const key = maybe orelse return;
    common.free(key.chain_modifiers);
    common.free(key.chain_keycodes);
    key.* = std.mem.zeroes(keybindings.Shortcut);
}
