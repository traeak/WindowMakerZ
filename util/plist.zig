//! Shorter ways to use the property lists of lib/base.

const std = @import("std");
const c = @import("common.zig").c;
const proplist = @import("base").proplist;

pub const PropList = proplist.PropList;

/// For the names in styles and in the settings of the window manager.
pub fn ignoreCase() void {
    proplist.case_sensitive = false;
}

pub fn read(path: [*:0]const u8) ?*PropList {
    return proplist.readFile(std.mem.span(path));
}

/// Takes both forms.
pub fn parse(c_text: [*:0]const u8) ?*PropList {
    const text = std.mem.span(c_text);
    return proplist.parseText(.ofText(text), text, null);
}

/// An array of strings.
pub fn newList(texts: []const [*:0]const u8) *PropList {
    const list: *PropList = .createArray(&.{});
    for (texts) |text| list.add(.createString(std.mem.span(text)));
    return list;
}

pub fn newDictionary() *PropList {
    return .create(.{ .dictionary = .empty });
}

/// Nothing if it is no array, or too short.
pub fn at(list: *const PropList, index: usize) ?*PropList {
    const items = list.items() orelse return null;
    return if (index < items.len) items[index] else null;
}

/// An item that the array has. The new one then belongs to the array.
pub fn replace(list: *PropList, index: usize, item: *PropList) void {
    const old = &list.array().?.items[index];
    old.*.release();
    old.* = item;
}

pub fn getText(dictionary: *const PropList, name: [:0]const u8) ?[:0]const u8 {
    return (dictionary.get(name) orelse return null).text();
}

pub fn putText(dictionary: *PropList, name: []const u8, text: []const u8) void {
    const value: *PropList = .createString(text);
    defer value.release();
    dictionary.set(name, value);
}

/// In the older form.
pub fn print(list: *const PropList) void {
    _ = c.puts(list.describe(true));
}

/// For our own settings. Returns the exit status of the program.
pub fn write(list: *const PropList, path: [*:0]const u8, program: [*:0]const u8) c_int {
    return finish(proplist.saveFile(list, path), path, program);
}

/// For a file that the user has named, anywhere.
pub fn writeNamed(list: *const PropList, path: [*:0]const u8, program: [*:0]const u8) c_int {
    return finish(proplist.saveNamedFile(list, path), path, program);
}

fn finish(is_written: bool, path: [*:0]const u8, program: [*:0]const u8) c_int {
    if (is_written) return 0;
    _ = c.fprintf(c.stderr, "%s: could not write \"%s\"\n", program, path);
    return 1;
}
