//! The settings of Window Maker, as the sections show and change them.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;

/// Valid until it changes.
pub fn string(name: [*:0]const u8) ?[:0]const u8 {
    const value: [*:0]const u8 = c.GetStringForKey(name) orelse return null;
    return std.mem.span(value);
}

/// 0 if there is none.
pub fn integer(name: [*:0]const u8) c_int {
    return c.GetIntegerForKey(name);
}

pub fn boolean(name: [*:0]const u8) bool {
    return c.GetBoolForKey(name) != 0;
}

/// From 0 to 4.
pub fn speed(name: [*:0]const u8) usize {
    return @intCast(c.GetSpeedForKey(name));
}

pub fn setString(name: [*:0]const u8, value: [*:0]const u8) void {
    c.SetStringForKey(value, name);
}

pub fn setInteger(name: [*:0]const u8, value: c_int) void {
    c.SetIntegerForKey(value, name);
}

pub fn setBoolean(name: [*:0]const u8, value: bool) void {
    c.SetBoolForKey(@intFromBool(value), name);
}

pub fn setSpeed(name: [*:0]const u8, value: usize) void {
    c.SetSpeedForKey(@intCast(value), name);
}

/// The number at the beginning of the text, or 0.
pub fn parse(text: []const u8) c_int {
    const copy = common.gpa.dupeSentinel(u8, text, 0) catch common.oom();
    defer common.gpa.free(copy);
    var value: c_int = 0;
    return if (c.sscanf(copy, "%i", &value) == 1) value else 0;
}

pub fn eql(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
