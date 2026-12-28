//! The settings of Window Maker, as the sections show and change them.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const PropList = @import("base").proplist.PropList;
const settingsfile = @import("settingsfile.zig");

/// Of the user. The sections change it only with their `store`.
pub var own: settingsfile.SettingsFile = undefined;
/// Valid after it was loaded.
pub var system_path: [:0]const u8 = undefined;

/// There are none if this fails.
pub fn loadOwn() settingsfile.ReadError!void {
    try own.load("WindowMaker");
}

/// Those for everybody, which are only read.
pub fn loadSystem() settingsfile.ReadError!void {
    system_path = std.mem.span(@as([*:0]const u8, c.wglobaldefaultspathfordomain("WindowMaker")));
    own.system = settingsfile.read(system_path) catch |err| {
        own.system = settingsfile.empty();
        return err;
    };
}

/// Valid until it changes.
pub fn object(name: [:0]const u8) ?*PropList {
    return own.contents.get(name) orelse (own.system orelse return null).get(name);
}

/// The name has to stay valid, as for the others that set something.
pub fn setObject(name: [:0]const u8, value: *PropList) void {
    own.set(name, value);
}

/// Takes the setting out if it is "None". That for everybody is used then.
pub fn removeNone(name: [:0]const u8) void {
    own.removeNone(name);
}

/// Valid until it changes.
pub fn string(name: [:0]const u8) ?[:0]const u8 {
    return (object(name) orelse return null).text();
}

pub fn isSet(name: [:0]const u8) bool {
    return object(name) != null;
}

/// 0 if there is none.
pub fn integer(name: [:0]const u8) c_int {
    return parse(string(name) orelse return 0);
}

pub fn boolean(name: [:0]const u8) bool {
    const value = string(name) orelse return false;
    return parse(value) != 0 or eql(value, "YES") or eql(value, "Y");
}

const speeds = [_][:0]const u8{ "ultraslow", "slow", "medium", "fast", "ultrafast" };

/// From 0 to 4.
pub fn speed(name: [:0]const u8) usize {
    const medium = 2;
    const value = string(name) orelse return medium;
    for (speeds, 0..) |known, i| if (eql(value, known)) return i;
    common.warning(@src(), common.tr("bad speed value for option %s; using default Medium"), .{name.ptr});
    return medium;
}

pub fn setString(name: [:0]const u8, value: []const u8) void {
    own.setText(name, value);
}

pub fn setInteger(name: [:0]const u8, value: c_int) void {
    var buffer: [16]u8 = undefined;
    setString(name, std.fmt.bufPrintSentinel(&buffer, "{d}", .{value}, 0) catch unreachable);
}

pub fn setBoolean(name: [:0]const u8, value: bool) void {
    setString(name, if (value) "YES" else "NO");
}

pub fn setSpeed(name: [:0]const u8, value: usize) void {
    setString(name, speeds[value]);
}

/// Null for those that are not texts. Valid until it changes.
pub fn Texts(comptime n: usize) type {
    return [n]?[:0]const u8;
}

/// Null if there is none.
pub fn texts(comptime n: usize, name: [:0]const u8) error{Invalid}!?Texts(n) {
    const array = object(name) orelse return null;
    const items = array.items() orelse return error.Invalid;
    if (items.len != n) return error.Invalid;
    var result: Texts(n) = undefined;
    for (&result, items) |*text, item| text.* = item.text();
    return result;
}

/// Those of an array of any length that are texts. Null if there is none.
pub fn allTexts(allocator: std.mem.Allocator, name: [:0]const u8) error{ Invalid, OutOfMemory }!?[]const [:0]const u8 {
    const array = object(name) orelse return null;
    const items = array.items() orelse return error.Invalid;
    var result: std.ArrayList([:0]const u8) = .empty;
    errdefer result.deinit(allocator);
    for (items) |item| if (item.text()) |text| try result.append(allocator, text);
    return try result.toOwnedSlice(allocator);
}

pub fn setTexts(name: [:0]const u8, values: []const []const u8) void {
    const array: *PropList = .createArray(values);
    defer array.release();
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
