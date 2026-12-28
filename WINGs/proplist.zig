//! The interface of the property lists for C.

const std = @import("std");
const cast = @import("cast").cast;
const common = @import("common.zig");
const proplist = @import("proplist");
const append = proplist.append;
const gpa = common.gpa;
const oom = common.oom;
const put = proplist.put;
const remove = proplist.remove;
const tr = common.tr;

/// WMPropList. Containers hold a reference to each of their items.
pub const PropList = proplist.PropList;

export fn WMPLSetCaseSensitive(sensitive: c_int) void {
    proplist.case_sensitive = sensitive != 0;
}

export fn WMCreatePLString(string: ?[*:0]const u8) ?*PropList {
    return .createString(std.mem.span(string orelse return null));
}

/// The arguments end with NULL.
export fn WMCreatePLArray(first: ?*PropList, ...) callconv(.c) *PropList {
    const plist: *PropList = .create(.{ .array = .empty });
    var args = @cVaStart();
    defer @cVaEnd(&args);
    var next = first;
    while (next) |item| : (next = @cVaArg(&args, ?*PropList)) {
        append(&plist.value.array, item.retain());
    }
    return plist;
}

/// The arguments are pairs of a key and a value, and end with NULL.
export fn WMCreatePLDictionary(first_key: ?*PropList, first_value: ?*PropList, ...) callconv(.c) *PropList {
    const plist: *PropList = .create(.{ .dictionary = .empty });
    var args = @cVaStart();
    defer @cVaEnd(&args);
    var next_key = first_key;
    var next_value = first_value;
    while (next_key) |key| {
        const value = next_value orelse break;
        put(&plist.value.dictionary, key.retain(), value.retain());
        next_key = @cVaArg(&args, ?*PropList);
        if (next_key != null) next_value = @cVaArg(&args, ?*PropList);
    }
    return plist;
}

export fn WMRetainPropList(plist: *PropList) *PropList {
    return plist.retain();
}

export fn WMReleasePropList(plist: *PropList) void {
    plist.release();
}

export fn WMInsertInPLArray(plist: *PropList, index: c_int, item: *PropList) void {
    const array = plist.array() orelse return;
    if (index < 0 or index > array.items.len) return;
    array.insert(gpa, cast(usize, index), item.retain()) catch oom();
}

export fn WMAddToPLArray(plist: *PropList, item: *PropList) void {
    append(plist.array() orelse return, item.retain());
}

export fn WMDeleteFromPLArray(plist: *PropList, index: c_int) void {
    const array = plist.array() orelse return;
    if (index < 0 or index >= array.items.len) return;
    array.orderedRemove(cast(usize, index)).release();
}

export fn WMPutInPLDictionary(plist: *PropList, key: *PropList, value: *PropList) void {
    put(plist.dict() orelse return, key.retain(), value.retain());
}

export fn WMRemoveFromPLDictionary(plist: *PropList, key: *PropList) void {
    remove(plist.dict() orelse return, key);
}

pub export fn WMMergePLDictionaries(dest: *PropList, source: *PropList, recursive: c_int) ?*PropList {
    const to = dest.dict() orelse return null;
    const from = source.dict() orelse return null;
    if (dest == source) return dest;

    for (from.keys(), from.values()) |key, value| {
        if (recursive != 0 and value.value == .dictionary) {
            if (to.get(key)) |old| if (old.value == .dictionary) {
                _ = WMMergePLDictionaries(old, value, recursive);
                continue;
            };
        }
        put(to, key.retain(), value.retain());
    }
    return dest;
}

export fn WMSubtractPLDictionaries(dest: *PropList, source: *PropList, recursive: c_int) ?*PropList {
    const from = dest.dict() orelse return null;
    const entries = source.dict() orelse return null;
    if (dest == source) {
        while (from.pop()) |entry| {
            entry.key.release();
            entry.value.release();
        }
        return dest;
    }

    for (entries.keys(), entries.values()) |key, value| {
        const old = from.get(key) orelse continue;
        if (value.eql(old)) {
            remove(from, key);
        } else if (recursive != 0) {
            _ = WMSubtractPLDictionaries(old, value, recursive);
        }
    }
    return dest;
}

/// 0 for strings and data.
export fn WMGetPropListItemCount(plist: *const PropList) c_int {
    return switch (plist.value) {
        .string, .data => 0,
        .array => |array| cast(c_int, array.items.len),
        .dictionary => |dictionary| cast(c_int, dictionary.count()),
    };
}

export fn WMIsPLString(plist: ?*const PropList) c_int {
    return @intFromBool(plist != null and plist.?.value == .string);
}

export fn WMIsPLArray(plist: ?*const PropList) c_int {
    return @intFromBool(plist != null and plist.?.value == .array);
}

export fn WMIsPLDictionary(plist: ?*const PropList) c_int {
    return @intFromBool(plist != null and plist.?.value == .dictionary);
}

export fn WMIsPropListEqualTo(plist: *const PropList, other: *const PropList) c_int {
    return @intFromBool(plist.eql(other));
}

export fn WMGetFromPLString(plist: *const PropList) ?[*:0]u8 {
    return if (plist.value == .string) plist.value.string.ptr else null;
}

export fn WMGetFromPLArray(plist: *PropList, index: c_int) ?*PropList {
    const array = plist.array() orelse return null;
    if (index < 0 or index >= array.items.len) return null;
    return array.items[cast(usize, index)];
}

pub export fn WMGetFromPLDictionary(plist: *PropList, key: *PropList) ?*PropList {
    const dictionary = plist.dict() orelse return null;
    return dictionary.get(key);
}

export fn WMGetPLDictionaryKeys(plist: *PropList) ?*PropList {
    const dictionary = plist.dict() orelse return null;
    const keys: *PropList = .create(.{ .array = .empty });
    for (dictionary.keys()) |key| append(&keys.value.array, key.retain());
    return keys;
}

export fn WMDeepCopyPropList(plist: *const PropList) *PropList {
    return plist.copy();
}

/// Takes both forms.
export fn WMCreatePropListFromDescription(c_text: [*:0]const u8) ?*PropList {
    const text = std.mem.span(c_text);
    return proplist.parseText(.ofText(text), text, null);
}

export fn WMGetPropListDescription(plist: *const PropList, indented: c_int) [*:0]u8 {
    return proplist.describe(plist, indented != 0);
}

export fn WMGetPropListJSON(plist: *const PropList) [*:0]u8 {
    return proplist.describeJson(plist);
}

pub export fn WMReadPropListFromFile(path: [*:0]const u8) ?*PropList {
    return proplist.readFile(std.mem.span(path));
}

const FILE = opaque {};
extern "c" fn popen(command: [*:0]const u8, mode: [*:0]const u8) ?*FILE;
extern "c" fn pclose(file: *FILE) c_int;
extern "c" fn fread(buffer: [*]u8, size: usize, count: usize, file: *FILE) usize;

/// The window manager buries its children only in the main loop, not while this
/// reads.
export fn WMReadPropListFromPipe(command: [*:0]const u8) ?*PropList {
    const file = popen(command, "r") orelse {
        common.err(@src(), tr("%s:could not open menu file"), .{command});
        return null;
    };
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    while (true) {
        const buffer = text.addManyAsSlice(gpa, 4096) catch oom();
        const n = fread(buffer.ptr, 1, buffer.len, file);
        text.shrinkRetainingCapacity(text.items.len - (buffer.len - n));
        if (n < buffer.len) break;
    }
    _ = pclose(file);
    return proplist.parseText(.ofText(text.items), text.items, command);
}

pub export fn WMWritePropListToFile(plist: *const PropList, path: [*:0]const u8) c_int {
    return @intFromBool(proplist.saveFile(plist, path));
}

export fn WMWritePropListToNamedFile(plist: *const PropList, path: [*:0]const u8) c_int {
    return @intFromBool(proplist.saveNamedFile(plist, path));
}

const testing = std.testing;

fn parse(text: [*:0]const u8) !*PropList {
    return WMCreatePropListFromDescription(text) orelse error.NotParsed;
}

fn expectText(expected: []const u8, plist: *PropList, indented: bool) !void {
    const text = std.mem.span(WMGetPropListDescription(plist, @intFromBool(indented)));
    defer gpa.free(text);
    try testing.expectEqualStrings(expected, text);
}

test "a changed entry keeps its place" {
    const plist = try parse("{Zoom = No; Alpha = 1; Menu = (b, a);}");
    defer plist.release();
    const key: *PropList = .createString("Alpha");
    const value: *PropList = .createString("2");
    WMPutInPLDictionary(plist, key, value);
    WMPutInPLDictionary(plist, key, value); // the same objects again
    key.release();
    value.release();
    try expectText("{Zoom = No;Alpha = 2;Menu = (b, a);}", plist, false);
}

test "merge and subtract" {
    const dest = try parse("{a = 1; b = {c = 2; d = 3;}; e = 4;}");
    defer dest.release();
    const source = try parse("{b = {c = 5;}; e = {f = 6;}; g = 7;}");
    defer source.release();
    _ = WMMergePLDictionaries(dest, source, 1);
    try expectText("{a = 1;b = {c = 5;d = 3;};e = {f = 6;};g = 7;}", dest, false);
    _ = WMSubtractPLDictionaries(dest, source, 1);
    try expectText("{a = 1;b = {d = 3;};}", dest, false);
    _ = WMSubtractPLDictionaries(dest, dest, 1);
    try expectText("{}", dest, false);
}

test "items outlive their container, and copies are independent" {
    const plist = try parse("{list = (a, b);}");
    const copy = WMDeepCopyPropList(plist);
    defer copy.release();
    const key: *PropList = .createString("list");
    defer key.release();
    const list = WMRetainPropList(WMGetFromPLDictionary(plist, key).?);
    defer list.release();
    plist.release();
    WMInsertInPLArray(list, 1, key);
    WMInsertInPLArray(list, 9, key); // ignored
    WMDeleteFromPLArray(list, 0);
    try expectText("(list, b)", list, false);
    try expectText("{list = (a, b);}", copy, false);
    try testing.expectEqual(0, WMIsPropListEqualTo(list, copy));
}

test "create from arguments" {
    const a: *PropList = .createString("a");
    defer a.release();
    const b: *PropList = .createString("b");
    defer b.release();
    const none: ?*PropList = null;
    const array = WMCreatePLArray(a, b, a, none);
    defer array.release();
    try expectText("(a, b, a)", array, false);
    const dictionary = WMCreatePLDictionary(a, b, b, array, none);
    defer dictionary.release();
    try expectText("{a = b;b = (a, b, a);}", dictionary, false);
    const empty = WMCreatePLDictionary(null, null);
    defer empty.release();
    try expectText("{}", empty, false);
}
