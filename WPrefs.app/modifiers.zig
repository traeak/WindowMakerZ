//! The keys that can be held while the mouse is used.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;

/// In the order of X.
const names = [8][:0]const u8{ N_("Shift"), N_("Lock"), N_("Control"), N_("Mod1"), N_("Mod2"), N_("Mod3"), N_("Mod4"), N_("Mod5") };

/// Its name here, or null if the setting has a wrong value or no key does this.
pub fn nameOf(display: *c.Display, setting: [*:0]const u8) ?[:0]const u8 {
    const index = c.ModifierFromKey(display, setting);
    return if (index < 0) null else tr(names[@intCast(index)]);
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
        const symbol = c.W_KeycodeToKeysym(display, code, @intCast(level));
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
