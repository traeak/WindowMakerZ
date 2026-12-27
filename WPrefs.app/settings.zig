//! The settings of Window Maker, as the sections show and change them.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;

/// Valid until it changes.
pub fn string(name: [*:0]const u8) ?[:0]const u8 {
    const value: [*:0]const u8 = c.GetStringForKey(name) orelse return null;
    return std.mem.span(value);
}

pub fn isSet(name: [*:0]const u8) bool {
    return c.GetObjectForKey(name) != null;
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

/// Null for those that are not texts. Valid until it changes.
pub fn Texts(comptime n: usize) type {
    return [n]?[:0]const u8;
}

/// Null if there is none.
pub fn texts(comptime n: usize, name: [*:0]const u8) error{Invalid}!?Texts(n) {
    const array = c.GetObjectForKey(name) orelse return null;
    if (c.WMIsPLArray(array) == 0 or c.WMGetPropListItemCount(array) != n) return error.Invalid;
    var result: Texts(n) = undefined;
    for (&result, 0..) |*text, i| {
        const item = c.WMGetFromPLArray(array, @intCast(i));
        text.* = if (c.WMIsPLString(item) != 0) std.mem.span(@as([*:0]const u8, c.WMGetFromPLString(item))) else null;
    }
    return result;
}

/// Those of an array of any length that are texts. Null if there is none.
pub fn allTexts(allocator: std.mem.Allocator, name: [*:0]const u8) error{ Invalid, OutOfMemory }!?[]const [:0]const u8 {
    const array = c.GetObjectForKey(name) orelse return null;
    if (c.WMIsPLArray(array) == 0) return error.Invalid;
    var result: std.ArrayList([:0]const u8) = .empty;
    errdefer result.deinit(allocator);
    for (0..@intCast(c.WMGetPropListItemCount(array))) |i| {
        const item = c.WMGetFromPLArray(array, @intCast(i));
        if (c.WMIsPLString(item) != 0) try result.append(allocator, std.mem.span(@as([*:0]const u8, c.WMGetFromPLString(item))));
    }
    return try result.toOwnedSlice(allocator);
}

pub fn setTexts(name: [*:0]const u8, values: []const [*:0]const u8) void {
    const array = c.WMCreatePLArray(@as(?*c.WMPropList, null), @as(?*c.WMPropList, null));
    defer c.WMReleasePropList(array);
    for (values) |value| {
        const item = c.WMCreatePLString(value);
        defer c.WMReleasePropList(item);
        c.WMAddToPLArray(array, item);
    }
    c.SetObjectForKey(array, name);
}

/// The number at the beginning of the text, or 0.
pub fn parse(text: []const u8) c_int {
    return parseNumber(c_int, "%i", text) orelse 0;
}

/// Null if the text does not begin with a number.
pub fn parseNumber(comptime T: type, comptime format: [:0]const u8, text: []const u8) ?T {
    const copy = common.gpa.dupeSentinel(u8, text, 0) catch common.oom();
    defer common.gpa.free(copy);
    var value: T = 0;
    return if (c.sscanf(copy, format, &value) == 1) value else null;
}

pub fn eql(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
