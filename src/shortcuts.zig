//! How the keys of a shortcut are shown and written.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const span = std.mem.span;

/// The same as in the configuration, such as "Mod1+Shift+Tab". The buffer stays as it is if
/// the key has no name.
export fn GetCanonicalShortcutLabel(modifiers: c_uint, symbol: c.KeySym, buffer: [*]u8, size: usize) c.Bool {
    const key = c.wKeysymName(symbol) orelse return c.False;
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
        if (modifiers & modifier[0] != 0) _ = c.wstrlcat(buffer, modifier[1], size);
    }
    _ = c.wstrlcat(buffer, key, size);
    return c.True;
}

/// For menus: the user may have chosen other labels for the modifiers. For wfree(), or null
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
        const modifier = c.wModifierNamed(name);
        if (modifier < 0) return c.wstrdup("bug");
        const label: ?[*:0]const u8 = c.wModifierLabel(modifier);
        text.appendSlice(gpa, span(label orelse name.ptr)) catch common.oom();
        rest = rest[end + 1 ..];
    }
    text.appendSlice(gpa, rest) catch common.oom();
    if (text.items.len == 0) return null;
    return (text.toOwnedSliceSentinel(gpa, 0) catch common.oom()).ptr;
}

/// With all keys of a chain. For wfree(), or null if there is no such key.
pub fn showKey(key: c.WShortKey) ?[*:0]u8 {
    var result = showOne(key.modifier, key.keycode) orelse return null;
    var i: usize = 0;
    while (i + 1 < key.chain_length) : (i += 1) {
        if (key.chain_keycodes[i] == 0) break;
        const next = showOne(key.chain_modifiers[i], key.chain_keycodes[i]) orelse break;
        defer c.wfree(next);
        const before = result;
        defer c.wfree(before);
        result = (std.fmt.allocPrintSentinel(gpa, "{s} {s}", .{ before, next }, 0) catch common.oom()).ptr;
    }
    return result;
}

fn showOne(modifiers: c_uint, key: c.KeyCode) ?[*:0]u8 {
    var buffer: [c.MAX_SHORTCUT_LENGTH]u8 = undefined;
    if (GetCanonicalShortcutLabel(modifiers, c.wKeysymOf(key), &buffer, buffer.len) == 0) return null;
    return show(@ptrCast(&buffer));
}

export fn wShortKeyFree(maybe: ?*c.WShortKey) void {
    const key = maybe orelse return;
    c.wfree(key.chain_modifiers);
    c.wfree(key.chain_keycodes);
    key.* = std.mem.zeroes(c.WShortKey);
}
