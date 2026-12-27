//! Reads a shortcut from the keyboard, which can be several keys one after the other.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const c = common.c;
const gpa = common.gpa;

/// Waits for the keys. Other events are handled meanwhile, and what they call can end it by setting
/// "capturing" to 0. The result is null then, and otherwise belongs to the caller.
pub export fn capture_shortcut(display: *c.Display, capturing: *c.Bool, capitals: c.Bool) ?[*:0]u8 {
    const setting = settings.integer("KeychainTimeoutDelay");
    const timeout = if (setting > 0) setting else 300;
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    while (capturing.* != 0) {
        if (text.items.len > 0 and c.XPending(display) == 0) {
            _ = c.XFlush(display);
            var descriptors = [_]std.posix.pollfd{.{ .fd = c.XConnectionNumber(display), .events = std.posix.POLL.IN, .revents = 0 }};
            // There is no other key after this one
            if ((std.posix.poll(&descriptors, timeout) catch 0) == 0) break;
            continue;
        }
        var event: c.XEvent = undefined;
        c.WMNextEvent(display, &event);
        if (event.type == c.KeyPress) {
            append(&text, display, &event.xkey, capitals != 0) catch common.oom();
        } else if (host_zig.HandleSectionEvent(&event) == 0) {
            _ = c.WMHandleEvent(&event);
        }
    }
    if (capturing.* == 0) return null;
    capturing.* = 0;
    return gpa.dupeSentinel(u8, text.items, 0) catch common.oom();
}

fn append(text: *std.ArrayList(u8), display: *c.Display, event: *const c.XKeyEvent, capitals: bool) error{OutOfMemory}!void {
    if (event.keycode == 0) return;
    const num_lock = numLockMask(display);
    const name = keyName(display, @intCast(event.keycode), event.state & num_lock != 0, capitals) orelse return;
    if (text.items.len > 0) try text.append(gpa, ' ');
    for (modifiers) |modifier| {
        const mask, const prefix = modifier;
        if (event.state & mask != 0 and mask != num_lock) try text.appendSlice(gpa, prefix);
    }
    try text.appendSlice(gpa, name);
}

const modifiers = [_]struct { c_uint, []const u8 }{
    .{ c.ControlMask, "Control+" },
    .{ c.ShiftMask, "Shift+" },
    .{ c.Mod1Mask, "Mod1+" },
    .{ c.Mod2Mask, "Mod2+" },
    .{ c.Mod3Mask, "Mod3+" },
    .{ c.Mod4Mask, "Mod4+" },
    .{ c.Mod5Mask, "Mod5+" },
};

/// Null for modifiers and for keys that have none. Num Lock only matters for the numeric keypad.
fn keyName(display: *c.Display, code: c.KeyCode, num_lock: bool, capitals: bool) ?[]const u8 {
    var symbol = c.W_KeycodeToKeysym(display, code, 0);
    if (num_lock) {
        const shifted = c.W_KeycodeToKeysym(display, code, 1);
        if (shifted >= c.XK_KP_Space and shifted <= c.XK_KP_Equal) symbol = shifted;
    }
    if (capitals) {
        var lower: c.KeySym = undefined;
        var upper: c.KeySym = undefined;
        c.XConvertCase(symbol, &lower, &upper);
        // Window Maker looks for the key that has the symbol
        if (c.XKeysymToKeycode(display, upper) != 0) symbol = upper;
    }
    if (isModifier(symbol)) return null;
    const name: [*:0]const u8 = c.XKeysymToString(symbol) orelse return null;
    return std.mem.span(name);
}

/// As IsModifierKey() of Xlib.
fn isModifier(symbol: c.KeySym) bool {
    return switch (symbol) {
        c.XK_Shift_L...c.XK_Hyper_R, c.XK_ISO_Lock...c.XK_ISO_Level5_Lock, c.XK_Mode_switch, c.XK_Num_Lock => true,
        else => false,
    };
}

/// The modifier that Num Lock is, or 0.
fn numLockMask(display: *c.Display) c_uint {
    const code = c.XKeysymToKeycode(display, c.XK_Num_Lock);
    if (code == 0) return 0;
    const mapping: *c.XModifierKeymap = c.XGetModifierMapping(display) orelse return 0;
    defer _ = c.XFreeModifiermap(mapping);
    const n: usize = @intCast(mapping.max_keypermod);
    const place = std.mem.findScalar(c.KeyCode, mapping.modifiermap[0 .. 8 * n], code) orelse return 0;
    return @as(c_uint, 1) << @intCast(place / n);
}
