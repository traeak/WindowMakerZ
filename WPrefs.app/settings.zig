//! The settings of Window Maker, as the sections show and change them.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const PropList = c.WMPropList;

/// Those of the user, which are saved.
var own: *PropList = undefined;
/// Those for everybody. They are only read.
var system: *PropList = undefined;
/// Valid after they were loaded.
pub var own_path: [*:0]const u8 = undefined;
pub var system_path: [*:0]const u8 = undefined;

pub const Error = error{ Unreadable, Damaged };

/// There are none if this fails.
pub fn loadOwn() Error!void {
    own_path = c.wdefaultspathfordomain("WindowMaker");
    own = read(own_path) catch |err| {
        own = noSettings();
        return err;
    };
}

pub fn loadSystem() Error!void {
    system_path = c.wglobaldefaultspathfordomain("WindowMaker");
    system = read(system_path) catch |err| {
        system = noSettings();
        return err;
    };
}

fn noSettings() *PropList {
    return c.WMCreatePLDictionary(@as(?*PropList, null), @as(?*PropList, null)).?;
}

fn read(path: [*:0]const u8) Error!*PropList {
    const contents: *PropList = c.WMReadPropListFromFile(path) orelse return error.Unreadable;
    if (c.WMIsPLDictionary(contents) != 0) return contents;
    c.WMReleasePropList(contents);
    return error.Damaged;
}

/// Without those that are the same for everybody.
pub fn save() error{NotSaved}!void {
    const names = c.WMGetPLDictionaryKeys(system);
    defer c.WMReleasePropList(names);
    for (0..@intCast(c.WMGetPropListItemCount(names))) |i| {
        const name = c.WMGetFromPLArray(names, @intCast(i));
        const value = c.WMGetFromPLDictionary(own, name) orelse continue;
        if (c.WMIsPropListEqualTo(value, c.WMGetFromPLDictionary(system, name)) != 0) c.WMRemoveFromPLDictionary(own, name);
    }
    if (c.WMWritePropListToFile(own, own_path) == 0) return error.NotSaved;
}

/// Valid until it changes.
pub fn object(name: [*:0]const u8) ?*PropList {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    return c.WMGetFromPLDictionary(own, key) orelse c.WMGetFromPLDictionary(system, key);
}

pub fn setObject(name: [*:0]const u8, value: ?*PropList) void {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    c.WMPutInPLDictionary(own, key, value);
}

/// That for everybody is used then.
pub fn remove(name: [*:0]const u8) void {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    c.WMRemoveFromPLDictionary(own, key);
}

/// Valid until it changes.
pub fn string(name: [*:0]const u8) ?[:0]const u8 {
    const value = object(name) orelse return null;
    if (c.WMIsPLString(value) == 0) return null;
    return std.mem.span(@as([*:0]const u8, c.WMGetFromPLString(value)));
}

pub fn isSet(name: [*:0]const u8) bool {
    return object(name) != null;
}

/// 0 if there is none.
pub fn integer(name: [*:0]const u8) c_int {
    return parse(string(name) orelse return 0);
}

pub fn boolean(name: [*:0]const u8) bool {
    const value = string(name) orelse return false;
    return parse(value) != 0 or eql(value, "YES") or eql(value, "Y");
}

const speeds = [_][:0]const u8{ "ultraslow", "slow", "medium", "fast", "ultrafast" };

/// From 0 to 4.
pub fn speed(name: [*:0]const u8) usize {
    const medium = 2;
    const value = string(name) orelse return medium;
    for (speeds, 0..) |known, i| if (eql(value, known)) return i;
    common.warning(@src(), common.tr("bad speed value for option %s; using default Medium"), .{name});
    return medium;
}

pub fn setString(name: [*:0]const u8, value: [*:0]const u8) void {
    const text = c.WMCreatePLString(value);
    defer c.WMReleasePropList(text);
    setObject(name, text);
}

pub fn setInteger(name: [*:0]const u8, value: c_int) void {
    var buffer: [16]u8 = undefined;
    setString(name, std.fmt.bufPrintSentinel(&buffer, "{d}", .{value}, 0) catch unreachable);
}

pub fn setBoolean(name: [*:0]const u8, value: bool) void {
    setString(name, if (value) "YES" else "NO");
}

pub fn setSpeed(name: [*:0]const u8, value: usize) void {
    setString(name, speeds[value]);
}

/// Null for those that are not texts. Valid until it changes.
pub fn Texts(comptime n: usize) type {
    return [n]?[:0]const u8;
}

/// Null if there is none.
pub fn texts(comptime n: usize, name: [*:0]const u8) error{Invalid}!?Texts(n) {
    const array = object(name) orelse return null;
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
    const array = object(name) orelse return null;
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
    setObject(name, array);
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
