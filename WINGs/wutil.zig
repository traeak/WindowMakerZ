//! The parts of WUtil that are written in Zig. They export the C functions
//! declared in WUtil.h. New Zig code should use the containers of the standard
//! library directly.

const std = @import("std");

comptime {
    _ = @import("array.zig");
    _ = @import("hashtable.zig");
}

const PropList = opaque {};
extern fn WMCreatePropListFromDescription(desc: [*:0]const u8) ?*PropList;
extern fn WMCreatePLString(str: [*:0]const u8) *PropList;
extern fn WMGetPropListDescription(plist: *PropList, indented: c_int) [*:0]u8;
extern fn WMPutInPLDictionary(plist: *PropList, key: *PropList, value: *PropList) void;
extern fn WMReleasePropList(plist: *PropList) void;
extern fn wfree(ptr: ?*anyopaque) void;

test "a dollar sign is written with quotes, and read without them too" {
    const list = WMCreatePropListFromDescription("($HOME, \"$HOME\")").?;
    defer WMReleasePropList(list);
    const text = WMGetPropListDescription(list, 0);
    defer wfree(text);
    try std.testing.expectEqualStrings("(\"$HOME\", \"$HOME\")", std.mem.span(text));
}

test "a property list keeps its order, also when an entry changes" {
    const dict = WMCreatePropListFromDescription("{Zoom = No; Alpha = 1; Menu = (b, a);}").?;
    defer WMReleasePropList(dict);
    const key = WMCreatePLString("Alpha");
    const value = WMCreatePLString("2");
    WMPutInPLDictionary(dict, key, value);
    WMPutInPLDictionary(dict, key, value); // the same objects again
    WMReleasePropList(key);
    WMReleasePropList(value);

    const text = WMGetPropListDescription(dict, 0);
    defer wfree(text);
    try std.testing.expectEqualStrings("{Zoom = No;Alpha = 2;Menu = (b, a);}", std.mem.span(text));
}
