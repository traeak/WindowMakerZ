//! The keys that can be held while the mouse is used.

const std = @import("std");
const common = @import("common.zig");
const keyboard = @import("keyboard.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;

/// In the order of X.
const names = [8][:0]const u8{ N_("Shift"), N_("Lock"), N_("Control"), N_("Mod1"), N_("Mod2"), N_("Mod3"), N_("Mod4"), N_("Mod5") };

/// Its name here, or null if the setting has a wrong value or no key does this.
pub fn nameOf(display: *c.Display, setting: [*:0]const u8) ?[:0]const u8 {
    return tr(names[indexOf(display, std.mem.span(setting)) orelse return null]);
}

/// What the modifiers mean whose use X does not define.
const Meaning = enum { meta, super, hyper, alt, mode };
/// 0 is for those that are on no key.
const Meanings = std.EnumArray(Meaning, u3);

var meanings: ?Meanings = null;

fn indexOf(display: *c.Display, setting: []const u8) ?u3 {
    if (meanings == null) meanings = readMeanings(display);
    const all = [_]struct { []const u8, u3 }{
        .{ "SHIFT", c.ShiftMapIndex },        .{ "CONTROL", c.ControlMapIndex },
        .{ "ALT", meanings.?.get(.alt) },     .{ "META", meanings.?.get(.meta) },
        .{ "SUPER", meanings.?.get(.super) }, .{ "HYPER", meanings.?.get(.hyper) },
        .{ "MOD1", c.Mod1MapIndex },          .{ "MOD2", c.Mod2MapIndex },
        .{ "MOD3", c.Mod3MapIndex },          .{ "MOD4", c.Mod4MapIndex },
        .{ "MOD5", c.Mod5MapIndex },
    };
    for (all, 0..) |one, i| if (std.ascii.eqlIgnoreCase(setting, one[0])) return if (one[1] == 0 and i > 0) null else one[1];
    return null;
}

/// The way to find out comes from event-Xt.c of XEmacs.
fn readMeanings(display: *c.Display) Meanings {
    var found: Meanings = .initFill(0);
    const mapping: *c.XModifierKeymap = c.XGetModifierMapping(display) orelse {
        common.warning(@src(), tr("XGetModifierMapping returned NULL, there is no modifier or no memory"), .{});
        return found;
    };
    defer _ = c.XFreeModifiermap(mapping);
    const n: usize = @intCast(mapping.max_keypermod);
    for (0..8) |i| for (mapping.modifiermap[i * n ..][0..n]) |code| {
        var last: c.KeySym = c.NoSymbol;
        for ([_]usize{ 0, 2 }) |level| {
            const symbol: c.KeySym = if (code == 0) c.NoSymbol else keyboard.symbolOf(display, code, level);
            if (symbol == last) continue;
            last = symbol;
            note(&found, .{ .code = code, .symbol = symbol, .modifier = @intCast(i) });
        }
    };

    if (found.get(.meta) == 0) {
        found.set(.meta, found.get(.alt));
        found.set(.alt, 0);
    }
    // Xlib looks after this one itself, so the modifier cannot mean anything else
    const mode = found.get(.mode);
    if (mode != 0) for ([_]Meaning{ .meta, .hyper, .super, .alt }) |meaning| {
        if (found.get(meaning) != mode) continue;
        common.warning(@src(), tr("%s is being used for both %s and %s"), .{ technical_names[mode], "Mode_switch", nameOfMeaning(meaning) });
        found.set(meaning, 0);
        break;
    };
    return found;
}

const technical_names = [8][*:0]const u8{ "ModShift", "ModLock", "ModControl", "Mod1", "Mod2", "Mod3", "Mod4", "Mod5" };

fn nameOfMeaning(meaning: Meaning) [*:0]const u8 {
    return switch (meaning) {
        .meta => "Meta",
        .super => "Super",
        .hyper => "Hyper",
        .alt => "Alt",
        .mode => "Mode_switch",
    };
}

const Cause = struct {
    code: c.KeyCode,
    symbol: c.KeySym,
    modifier: u3,

    fn name(cause: Cause) [*:0]const u8 {
        return c.XKeysymToString(cause.symbol);
    }

    fn isNonsense(cause: Cause) void {
        common.warning(@src(), tr("%s (0x%x) generates %s which is nonsensical"), .{ cause.name(), @as(c_uint, cause.code), technical_names[cause.modifier] });
    }
};

fn note(found: *Meanings, cause: Cause) void {
    const modifier = cause.modifier;
    const meaning: Meaning = switch (cause.symbol) {
        c.XK_Mode_switch => .mode,
        c.XK_Meta_L, c.XK_Meta_R => .meta,
        c.XK_Super_L, c.XK_Super_R => .super,
        c.XK_Hyper_L, c.XK_Hyper_R => .hyper,
        c.XK_Alt_L, c.XK_Alt_R => .alt,
        c.XK_Control_L, c.XK_Control_R => return if (modifier != c.ControlMapIndex) cause.isNonsense(),
        c.XK_Shift_L, c.XK_Shift_R => return if (modifier != c.ShiftMapIndex) cause.isNonsense(),
        c.XK_Shift_Lock, c.XK_Caps_Lock => return if (modifier != c.LockMapIndex) cause.isNonsense(),
        // Some systems have modifiers on other keys for no reason
        else => return,
    };
    const before = found.get(meaning);
    if (before != 0 and before != modifier)
        common.warning(@src(), tr("%s (0x%x) generates both %s and %s which is nonsensical"), .{ cause.name(), @as(c_uint, cause.code), technical_names[before], technical_names[modifier] });
    if (modifier <= c.ControlMapIndex) return cause.isNonsense();
    if (meaning != .mode) for ([_]Meaning{ .meta, .super, .hyper, .alt }) |other| {
        if (other == meaning or found.get(other) != modifier) continue;
        return common.warning(@src(), tr("%s (0x%x) generates %s which is generated by %s"), .{ cause.name(), @as(c_uint, cause.code), technical_names[modifier], nameOfMeaning(other) });
    };
    found.set(meaning, modifier);
}

/// The names of the modifiers and in parentheses those of their keys, never without any.
pub fn list(display: *c.Display, arena: std.mem.Allocator) error{OutOfMemory}![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    const mapping: ?*c.XModifierKeymap = c.XGetModifierMapping(display);
    defer if (mapping) |keys| {
        _ = c.XFreeModifiermap(keys);
    };
    if (mapping == null or mapping.?.max_keypermod == 0) {
        common.warning(@src(), tr("could not retrieve keyboard modifier mapping"), .{});
    } else {
        const n: usize = @intCast(mapping.?.max_keypermod);
        for (names, 0..) |name, i| try addKeys(&found, arena, tr(name), display, mapping.?.modifiermap[i * n ..][0..n]);
    }
    // There has to be something to choose
    if (found.items.len == 0) try found.appendSlice(arena, &.{ "Mod1", "Mod2", "Mod3", "Mod4", "Mod5" });
    return found.items;
}

fn addKeys(found: *std.ArrayList([]const u8), arena: std.mem.Allocator, modifier: []const u8, display: *c.Display, codes: []const c.KeyCode) error{OutOfMemory}!void {
    var keys: std.ArrayList([]const u8) = .empty;
    for (codes) |code| {
        const key = keyName(display, code) orelse continue;
        if (contains(key, "_Lock") or contains(key, "Shift") or contains(key, "Control")) continue;
        try keys.append(arena, key);
    }
    var i: usize = 0;
    while (i < keys.items.len) : (i += 1) {
        const key = withoutSide(keys.items[i]);
        try found.append(arena, try std.fmt.allocPrint(arena, "{s} ({s})", .{ modifier, key }));
        // The same one at the other side of the keyboard
        for (keys.items[i + 1 ..], i + 1..) |other, j| if (contains(other, key)) {
            _ = keys.orderedRemove(j);
            break;
        };
    }
}

fn keyName(display: *c.Display, code: c.KeyCode) ?[]const u8 {
    if (code == 0) return null;
    for (0..4) |level| {
        const symbol = keyboard.symbolOf(display, code, level);
        if (symbol == c.NoSymbol) continue;
        const name: [*:0]const u8 = c.XKeysymToString(symbol) orelse return null;
        return std.mem.span(name);
    }
    return null;
}

fn withoutSide(key: []const u8) []const u8 {
    const left = key[0 .. std.mem.find(u8, key, "_L") orelse key.len];
    return left[0 .. std.mem.find(u8, left, "_R") orelse left.len];
}

fn contains(text: []const u8, part: []const u8) bool {
    return std.mem.find(u8, text, part) != null;
}
