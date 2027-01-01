//! Which key is which: their names and numbers, what the modifiers mean, and the
//! language of the keyboard.
//!
//! Key symbols are the ones of X. Other systems use the same numbers.

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const events = @import("events.zig");
const preferences = @import("../preferences.zig");
const c = common.c;
const tr = common.tr;

// Keys

/// NoSymbol if there is none with this name.
pub fn wKeysymNamed(name: [*:0]const u8) c.KeySym {
    return c.XStringToKeysym(name);
}

pub fn wKeysymName(symbol: c.KeySym) ?[*:0]const u8 {
    return c.XKeysymToString(symbol);
}

/// 0 if the keyboard has no such key.
pub fn wKeycodeOf(symbol: c.KeySym) c.KeyCode {
    return c.XKeysymToKeycode(display.dpy, symbol);
}

/// What the key means without modifiers.
pub fn wKeysymOf(key: c.KeyCode) c.KeySym {
    const map = Map.read(key, key) orelse return c.NoSymbol;
    defer map.deinit();
    return map.at(key, 0);
}

pub fn wKeysymOfEvent(event: *events.Event) c.KeySym {
    return c.XLookupKeysym(&event.x11.xkey, 0);
}

/// With the modifiers.
pub fn wKeysymTyped(event: *events.Event) c.KeySym {
    var symbol: c.KeySym = c.NoSymbol;
    _ = c.XLookupString(&event.x11.xkey, null, 0, &symbol, null);
    return symbol;
}

/// What the key writes, in Latin 1. Returns the length.
pub fn wTextOfKey(event: *events.Event, buffer: [*]u8, size: c_int) c_int {
    return c.XLookupString(&event.x11.xkey, buffer, size, null, null);
}

/// The symbols of some keys.
const Map = struct {
    first: c.KeyCode,
    last: c.KeyCode,
    each: usize,
    symbols: [*]c.KeySym,

    fn read(first: c.KeyCode, last: c.KeyCode) ?Map {
        var lowest: c_int = 0;
        var highest: c_int = 0;
        _ = c.XDisplayKeycodes(display.dpy, &lowest, &highest);
        if (first < lowest or last > highest) return null;
        var each: c_int = 0;
        const symbols = c.XGetKeyboardMapping(display.dpy, first, last - first + 1, &each) orelse return null;
        return .{ .first = first, .last = last, .each = @intCast(each), .symbols = symbols };
    }

    fn readAll() ?Map {
        var lowest: c_int = 0;
        var highest: c_int = 0;
        _ = c.XDisplayKeycodes(display.dpy, &lowest, &highest);
        return read(@intCast(lowest), @intCast(highest));
    }

    fn deinit(map: Map) void {
        _ = c.XFree(map.symbols);
    }

    fn at(map: Map, key: c.KeyCode, column: usize) c.KeySym {
        if (key < map.first or key > map.last or column >= map.each) return c.NoSymbol;
        return map.symbols[(key - map.first) * map.each + column];
    }
};

// Modifiers
//
// X has eight, and only Shift, Lock and Control have a meaning of their own. What
// Mod1 to Mod5 are depends on the keys that cause them: with Alt_L it is Alt, with
// Meta_L Meta, and so on (ICCCM). A symbol may belong to one modifier only.
// Many keyboards have no Meta. Alt is Meta there.

const Meaning = enum { meta, super, hyper, alt, mode };
const Meanings = std.EnumArray(Meaning, u3);

/// 0 for those that the keyboard does not have.
var masks: std.EnumArray(Meaning, c_int) = .initFill(0);

const modifier_names = [8][*:0]const u8{ "ModShift", "ModLock", "ModControl", "Mod1", "Mod2", "Mod3", "Mod4", "Mod5" };

/// Finds out what the modifiers of the keyboard mean.
pub fn wReadModifiers() void {
    const keys: *c.XModifierKeymap = c.XGetModifierMapping(display.dpy) orelse return;
    defer _ = c.XFreeModifiermap(keys);
    const map = Map.readAll() orelse return;
    defer map.deinit();

    var found: Meanings = .initFill(0);
    const each: usize = @intCast(keys.max_keypermod);
    for (0..8) |i| for (keys.modifiermap[i * each ..][0..each]) |key| {
        var last: c.KeySym = c.NoSymbol;
        for ([_]usize{ 0, 2 }) |column| {
            const symbol = map.at(key, column);
            if (symbol == last) continue;
            last = symbol;
            note(&found, .{ .key = key, .symbol = symbol, .modifier = @intCast(i) });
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
        common.warning(@src(), "%s is being used for both Mode_switch and %s.", .{ modifier_names[mode], nameOf(meaning) });
        found.set(meaning, 0);
        break;
    };

    for (std.enums.values(Meaning)) |meaning| {
        const modifier = found.get(meaning);
        masks.set(meaning, if (modifier == 0) 0 else @as(c_int, 1) << modifier);
    }
}

fn nameOf(meaning: Meaning) [*:0]const u8 {
    return switch (meaning) {
        .meta => "Meta",
        .super => "Super",
        .hyper => "Hyper",
        .alt => "Alt",
        .mode => "Mode_switch",
    };
}

const Cause = struct {
    key: c.KeyCode,
    symbol: c.KeySym,
    modifier: u3,

    fn name(cause: Cause) [*:0]const u8 {
        return c.XKeysymToString(cause.symbol);
    }

    fn isNonsense(cause: Cause) void {
        common.warning(@src(), tr("key %s (0x%x) generates %s, which is nonsensical"), .{ cause.name(), @as(c_uint, cause.key), modifier_names[cause.modifier] });
    }
};

fn note(found: *Meanings, cause: Cause) void {
    const meaning: Meaning = switch (cause.symbol) {
        c.XK_Mode_switch => .mode,
        c.XK_Meta_L, c.XK_Meta_R => .meta,
        c.XK_Super_L, c.XK_Super_R => .super,
        c.XK_Hyper_L, c.XK_Hyper_R => .hyper,
        c.XK_Alt_L, c.XK_Alt_R => .alt,
        c.XK_Control_L, c.XK_Control_R => return if (cause.modifier != c.ControlMapIndex) cause.isNonsense(),
        c.XK_Shift_L, c.XK_Shift_R => return if (cause.modifier != c.ShiftMapIndex) cause.isNonsense(),
        c.XK_Shift_Lock, c.XK_Caps_Lock => return if (cause.modifier != c.LockMapIndex) cause.isNonsense(),
        // Some systems have modifiers on other keys for no reason
        else => return,
    };
    const modifier = cause.modifier;
    const before = found.get(meaning);
    if (before != 0 and before != modifier)
        common.warning(@src(), tr("key %s (0x%x) generates both %s and %s, which is nonsensical"), .{ cause.name(), @as(c_uint, cause.key), modifier_names[before], modifier_names[modifier] });

    if (modifier <= c.ControlMapIndex) return cause.isNonsense();
    if (meaning != .mode) for ([_]Meaning{ .meta, .super, .hyper, .alt }) |other| {
        if (other == meaning or found.get(other) != modifier) continue;
        return common.warning(@src(), tr("key %s (0x%x) generates %s, which is generated by %s"), .{ cause.name(), @as(c_uint, cause.key), modifier_names[modifier], nameOf(other) });
    };
    found.set(meaning, modifier);
}

/// From the configuration. -1 if there is none with this name, or the keyboard
/// does not have it.
pub fn wModifierNamed(name: [*:0]const u8) c_int {
    const all = [_]struct { []const u8, c_int }{
        .{ "SHIFT", c.ShiftMask },       .{ "CONTROL", c.ControlMask },
        .{ "ALT", masks.get(.alt) },     .{ "META", masks.get(.meta) },
        .{ "SUPER", masks.get(.super) }, .{ "HYPER", masks.get(.hyper) },
        .{ "MOD1", c.Mod1Mask },         .{ "MOD2", c.Mod2Mask },
        .{ "MOD3", c.Mod3Mask },         .{ "MOD4", c.Mod4Mask },
        .{ "MOD5", c.Mod5Mask },
    };
    for (all) |one| {
        if (std.ascii.eqlIgnoreCase(std.mem.span(name), one[0]) and one[1] != 0) return one[1];
    }
    return -1;
}

/// For menus. Null if it has none.
pub fn wModifierLabel(mask: c_int) ?[*:0]const u8 {
    if (mask < 0) return null;
    // With the place in the configuration
    const all = [_]struct { c_int, usize, [*:0]const u8 }{
        .{ c.ShiftMask, 0, "Sh+" },
        .{ c.ControlMask, 1, "^" },
        .{ masks.get(.alt), 8, "A+" },
        .{ c.Mod1Mask, 2, "M1+" },
        .{ c.Mod2Mask, 3, "M2+" },
        .{ c.Mod3Mask, 4, "M3+" },
        .{ c.Mod4Mask, 5, "M4+" },
        .{ c.Mod5Mask, 6, "M5+" },
        .{ masks.get(.meta), 7, "M+" },
    };
    for (all) |one| {
        if (one[0] != mask) continue;
        return preferences.modifier_short_labels[one[1]] orelse one[2];
    }
    common.warning(@src(), tr("Can't convert keymask 0x%04X to a shortcut label"), .{mask});
    return null;
}

// Caps Lock

/// Makes the Caps Lock key another Control key, or the other way round. The key is
/// found by its place, so this also works if it was changed by somebody else or
/// before a restart. Does nothing if it is neither.
pub fn wMakeCapsLockControl(is_control: bool) void {
    const from: c.KeySym, const to: c.KeySym, const modifier: u8 =
        if (is_control) .{ c.XK_Caps_Lock, c.XK_Control_L, c.ControlMask } else .{ c.XK_Control_L, c.XK_Caps_Lock, c.LockMask };
    const parts = c.XkbKeyTypesMask | c.XkbKeySymsMask | c.XkbModifierMapMask;
    const known: *c.XkbDescRec = c.XkbGetMap(display.dpy, parts, c.XkbUseCoreKbd) orelse return;
    defer c.XkbFreeKeyboard(known, c.XkbAllComponentsMask, c.True);
    if (c.XkbGetNames(display.dpy, c.XkbKeyNamesMask, known) != c.Success) return;
    const names: *c.XkbNamesRec = known.names orelse return;
    const key: usize = for (known.min_key_code..@as(usize, known.max_key_code) + 1) |key| {
        if (std.mem.eql(u8, &names.keys[key].name, "CAPS")) break key;
    } else return;

    const map: *c.XkbClientMapRec = known.map orelse return;
    const place = map.key_sym_map[key];
    const groups: usize = place.group_info & 0xf;
    const symbols = map.syms[place.offset..][0 .. groups * place.width];
    if (symbols.len == 0 or symbols[0] != from) return;
    for (symbols) |*symbol| if (symbol.* != c.NoSymbol) {
        symbol.* = to;
    };
    map.modmap[key] = modifier;
    // Nobody could unlock it any more
    if (is_control) _ = c.XkbLockModifiers(display.dpy, c.XkbUseCoreKbd, c.LockMask, 0);

    // In one request, which also works while keys are down
    var changes: c.XkbMapChangesRec = std.mem.zeroes(c.XkbMapChangesRec);
    changes.changed = c.XkbKeySymsMask | c.XkbModifierMapMask;
    changes.first_key_sym = @intCast(key);
    changes.num_key_syms = 1;
    changes.first_modmap_key = @intCast(key);
    changes.num_modmap_keys = 1;
    _ = c.XkbChangeMap(display.dpy, known, &changes);
}

// Languages
//
// A keyboard has up to four groups of symbols, one for each language.

pub fn wLanguage() c_int {
    var state: c.XkbStateRec = undefined;
    _ = c.XkbGetState(display.dpy, c.XkbUseCoreKbd, &state);
    return state.group;
}

pub fn wUseLanguage(group: c_int) void {
    _ = c.XkbLockGroup(display.dpy, c.XkbUseCoreKbd, @intCast(group));
}

/// The one after this that the keyboard has. -1 if it does not say.
pub fn wNextLanguage(group: c_int) c_int {
    const keyboard: *c.XkbDescRec = c.XkbGetKeyboard(display.dpy, c.XkbAllComponentsMask, c.XkbUseCoreKbd) orelse return -1;
    defer c.XkbFreeKeyboard(keyboard, c.XkbAllComponentsMask, c.True);
    const names: *c.XkbNamesRec = keyboard.names orelse return -1;
    var i: c_int = 1;
    while (i <= c.XkbNumKbdGroups) : (i += 1) {
        const next = @mod(group + i, c.XkbNumKbdGroups);
        const atom = names.groups[@intCast(next)];
        if (atom == c.None) continue;
        const name: [*:0]u8 = c.XGetAtomName(display.dpy, atom) orelse continue;
        defer _ = c.XFree(name);
        if (name[0] != 0) return next;
    }
    return -1;
}

/// Two letters, such as Us. Empty if it is not known.
pub fn wLanguageLabel(group: c_int, label: *[3]u8) void {
    label.* = @splat(0);
    var kind: c.Atom = undefined;
    var format: c_int = 0;
    var count: c_ulong = 0;
    var left: c_ulong = 0;
    var data: ?[*]u8 = null;
    const rules = c.XInternAtom(display.dpy, "_XKB_RULES_NAMES", c.False);
    if (c.XGetWindowProperty(display.dpy, c.XDefaultRootWindow(display.dpy), rules, 0, 1024, c.False, c.XA_STRING, &kind, &format, &count, &left, @ptrCast(&data)) != c.Success) return;
    const bytes = data orelse return;
    defer _ = c.XFree(bytes);

    // The rules, the model, the layouts and more
    var parts = std.mem.splitScalar(u8, bytes[0..if (format == 8) count else 0], 0);
    _ = parts.next();
    _ = parts.next();
    var layouts = std.mem.splitScalar(u8, parts.next() orelse return, ',');
    for (0..@intCast(@max(0, group))) |_| _ = layouts.next() orelse return;
    const layout = layouts.next() orelse return;
    if (layout.len == 0 or !std.ascii.isAlphabetic(layout[0])) return;
    label[0] = std.ascii.toUpper(layout[0]);
    if (layout.len > 1 and std.ascii.isAlphabetic(layout[1])) label[1] = std.ascii.toLower(layout[1]);
}
