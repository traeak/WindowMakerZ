//! Shorter ways to use the property lists of WINGs.

const c = @import("common.zig").c;

pub fn get(dictionary: *c.WMPropList, name: [*:0]const u8) ?*c.WMPropList {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    return c.WMGetFromPLDictionary(dictionary, key);
}

pub fn textOf(value: ?*c.WMPropList) ?[*:0]const u8 {
    if (c.WMIsPLString(value) == 0) return null;
    return c.WMGetFromPLString(value);
}

/// The dictionary keeps `value`, the caller has to release it no more.
pub fn put(dictionary: *c.WMPropList, name: [*:0]const u8, value: ?*c.WMPropList) void {
    const key = c.WMCreatePLString(name);
    c.WMPutInPLDictionary(dictionary, key, value);
    c.WMReleasePropList(key);
    c.WMReleasePropList(value);
}
