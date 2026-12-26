//! Property lists, as far as the small tools need them. Values that these functions get still
//! belong to the caller, and those that they return belong to the list.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;

pub const PropList = c.WMPropList;

/// Nothing if it is no string.
pub fn textOf(maybe: ?*PropList) ?[:0]const u8 {
    if (!isText(maybe)) return null;
    return std.mem.span(@as([*:0]const u8, c.WMGetFromPLString(maybe)));
}

pub fn isText(maybe: ?*PropList) bool {
    return c.WMIsPLString(maybe) != 0;
}

pub fn isDictionary(maybe: ?*PropList) bool {
    return c.WMIsPLDictionary(maybe) != 0;
}

/// Nothing if it is no array, or too short.
pub fn at(list: *PropList, index: c_int) ?*PropList {
    return c.WMGetFromPLArray(list, index);
}

pub fn replace(list: *PropList, index: c_int, text: [*:0]const u8) void {
    const value = c.WMCreatePLString(text);
    defer c.WMReleasePropList(value);
    c.WMDeleteFromPLArray(list, index);
    c.WMInsertInPLArray(list, index, value);
}

/// An array of strings.
pub fn newList(texts: []const [*:0]const u8) *PropList {
    const list = c.WMCreatePLArray(null).?;
    for (texts) |text| add(list, c.WMCreatePLString(text).?);
    return list;
}

/// The value then belongs to the list.
pub fn add(list: *PropList, value: *PropList) void {
    defer c.WMReleasePropList(value);
    c.WMAddToPLArray(list, value);
}

pub fn newDictionary() *PropList {
    return c.WMCreatePLDictionary(null, null).?;
}

pub fn get(dictionary: *PropList, name: [*:0]const u8) ?*PropList {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    return c.WMGetFromPLDictionary(dictionary, key);
}

pub fn put(dictionary: *PropList, name: [*:0]const u8, value: *PropList) void {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    c.WMPutInPLDictionary(dictionary, key, value);
}

pub fn putText(dictionary: *PropList, name: [*:0]const u8, text: [*:0]const u8) void {
    const value = c.WMCreatePLString(text).?;
    defer c.WMReleasePropList(value);
    put(dictionary, name, value);
}

/// Of a dictionary. They stay the same if it changes.
pub const Keys = struct {
    list: *PropList,
    index: c_int = 0,

    pub fn of(dictionary: *PropList) Keys {
        return .{ .list = c.WMGetPLDictionaryKeys(dictionary).? };
    }

    pub fn deinit(keys: Keys) void {
        c.WMReleasePropList(keys.list);
    }

    pub fn next(keys: *Keys) ?*PropList {
        defer keys.index += 1;
        return at(keys.list, keys.index);
    }
};

/// For our own settings. Returns the exit status of the program.
pub fn write(list: *PropList, path: [*:0]const u8, program: [*:0]const u8) c_int {
    return finish(c.WMWritePropListToFile(list, path) != 0, path, program);
}

/// For a file that the user has named, anywhere.
pub fn writeNamed(list: *PropList, path: [*:0]const u8, program: [*:0]const u8) c_int {
    return finish(c.WMWritePropListToNamedFile(list, path) != 0, path, program);
}

fn finish(is_written: bool, path: [*:0]const u8, program: [*:0]const u8) c_int {
    if (is_written) return 0;
    _ = c.fprintf(c.stderr, "%s: could not write \"%s\"\n", program, path);
    return 1;
}
