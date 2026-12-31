//! Windows that want attention but should not take the focus: the icon of the program jumps
//! until the user goes there. And which windows should not, because the user has done
//! something else since the program was started.

const std = @import("std");
const common = @import("common.zig");
const ewmh = @import("ewmh.zig");
const global = @import("global.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const properties = @import("x11/properties.zig");
const screens = @import("screen.zig");
const superfluous = @import("superfluous.zig");
const windows = @import("window.zig");
const windowstates = @import("windowstates.zig");
const c = common.c;
const atom = ewmh.atom;

pub fn want(window: *windows.Window) void {
    if (window.flags.focused or window.flags.demands_attention) return;
    window.flags.demands_attention = true;
    windowstates.tell(window, false);
    show(window);
}

/// The user has seen it, or the program does not need it anymore. The caller tells the states.
pub fn forget(window: *windows.Window) void {
    if (!window.flags.demands_attention) return;
    window.flags.demands_attention = false;
    show(window);
}

pub fn show(window: *const windows.Window) void {
    superfluous.wAppBounceWhileUrgent(objects.wApplicationOf(window.main_window));
}

pub const Focus = enum { take, leave, ask };

/// For a new window that would get the focus.
pub fn focusFor(screen: *const screens.Screen, window: *const windows.Window, owner: ?*const windows.Window) Focus {
    // These are old ones
    if (screen.flags.startup) return .take;
    const time = startTime(window.client_win) orelse return .take;
    // It says so itself
    if (time == 0) return .leave;
    if (!preferences.prevent_focus_stealing) return .take;
    if (owner) |known| if (known.flags.focused) return .take;
    const focused: *const windows.Window = screen.focused_window orelse return .take;
    if (!focused.flags.focused) return .take;
    const last = userTime(focused.client_win) orelse return .take;
    // A program that was running already may only know when the user last used it, but not that
    // the user has started it again from the dock or a menu
    const launch: u32 = @truncate(global.timestamp.launch);
    if (launch != 0 and !isBefore(launch, last)) return .take;
    return if (isBefore(time, last)) .ask else .take;
}

/// Times have 32 bits, and begin at 0 again after seven weeks.
fn isBefore(time: u32, other: u32) bool {
    return @as(i32, @bitCast(time -% other)) < 0;
}

/// When the user did what led to this window. Null if the program does not tell.
fn startTime(window: c.Window) ?u32 {
    return userTime(window) orelse timeOfStart(window);
}

/// When the user last did something in this window.
fn userTime(window: c.Window) ?u32 {
    // Some change it often, so they have another window for it
    if (number(window, .wm_user_time_window, c.XA_WINDOW)) |other| {
        if (number(@intCast(other), .wm_user_time, c.XA_CARDINAL)) |time| return time;
    }
    return number(window, .wm_user_time, c.XA_CARDINAL);
}

fn number(window: c.Window, name: ewmh.Name, kind: c.Atom) ?u32 {
    const numbers = properties.wGetNumbers(window, atom(name), kind, 1, null) orelse return null;
    defer common.free(numbers);
    return @truncate(@as(c_ulong, @bitCast(numbers[0])));
}

/// Whoever starts a program gives it a name for that, which ends with _TIME and the time.
fn timeOfStart(window: c.Window) ?u32 {
    const id = properties.wGetText(window, atom(.startup_id), atom(.utf8_string), null) orelse return null;
    defer common.free(id);
    return timeIn(std.mem.span(id));
}

fn timeIn(id: []const u8) ?u32 {
    const mark = "_TIME";
    const place = std.mem.lastIndexOf(u8, id, mark) orelse return null;
    const time = std.fmt.parseInt(u64, id[place + mark.len ..], 10) catch return null;
    return @truncate(time);
}
