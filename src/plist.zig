//! Shorter ways to use the property lists of WUtil, for what does not use those of lib/base directly.

const std = @import("std");
const common = @import("common.zig");
const PropList = @import("base").proplist.PropList;
const c = common.c;

/// It is the same in both, only the type is another one.
pub fn of(list: ?*c.WMPropList) ?*PropList {
    return @ptrCast(@alignCast(list));
}

pub fn forC(list: ?*PropList) ?*c.WMPropList {
    return @ptrCast(list);
}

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

/// Everything that is no is also false, and nothing. Warns if it is no yes, either.
pub fn isTrue(value: ?*c.WMPropList) bool {
    const text = std.mem.span(textOf(value) orelse return false);
    const eql = std.ascii.eqlIgnoreCase;
    for ([_][]const u8{ "y", "t", "1", "yes", "true" }) |yes| if (eql(text, yes)) return true;
    for ([_][]const u8{ "n", "f", "0", "no", "false" }) |no| if (eql(text, no)) return false;
    common.warning(@src(), common.tr("can't convert \"%s\" to boolean"), .{text.ptr});
    return false;
}

/// Writes the file of the user, without what is the same for everybody.
pub fn save(domain: *const c.WDDomain) void {
    const own = withoutShared(domain) orelse {
        _ = c.WMWritePropListToFile(domain.dictionary, domain.path);
        return;
    };
    defer c.WMReleasePropList(own);
    _ = c.WMWritePropListToFile(own, domain.path);
}

fn withoutShared(domain: *const c.WDDomain) ?*c.WMPropList {
    if (c.WMIsPLDictionary(domain.dictionary) == 0) return null;
    const path = c.wglobaldefaultspathfordomain(domain.domain_name);
    defer c.wfree(path);
    // There is a warning if it cannot be read, but not if there is none
    var info: c.struct_stat = undefined;
    if (c.stat(path, &info) < 0) return null;
    const shared = c.WMReadPropListFromFile(path) orelse return null;
    defer c.WMReleasePropList(shared);
    if (c.WMIsPLDictionary(shared) == 0) return null;
    const own = c.WMDeepCopyPropList(domain.dictionary);
    _ = c.WMSubtractPLDictionaries(own, shared, c.True);
    return own;
}
