//! Shorter ways to use the property lists of WUtil, for what does not use those of lib/base directly.

const std = @import("std");
const common = @import("common.zig");
const paths = @import("base").paths;
const proplist = @import("base").proplist;
const PropList = proplist.PropList;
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
pub fn isTrue(value: ?*const PropList) bool {
    const text = (value orelse return false).text() orelse return false;
    const eql = std.ascii.eqlIgnoreCase;
    for ([_][]const u8{ "y", "t", "1", "yes", "true" }) |yes| if (eql(text, yes)) return true;
    for ([_][]const u8{ "n", "f", "0", "no", "false" }) |no| if (eql(text, no)) return false;
    common.warning(@src(), common.tr("can't convert \"%s\" to boolean"), .{text.ptr});
    return false;
}

/// Writes the file of the user, without what is the same for everybody.
pub fn save(domain: *const c.WDDomain) void {
    const all = of(domain.dictionary).?;
    const own = withoutShared(all, std.mem.span(domain.domain_name)) orelse {
        _ = proplist.saveFile(all, domain.path);
        return;
    };
    defer own.release();
    _ = proplist.saveFile(own, domain.path);
}

fn withoutShared(all: *const PropList, name: []const u8) ?*PropList {
    if (all.value != .dictionary) return null;
    const path = paths.ofGlobalDomain(name);
    defer common.gpa.free(path);
    // There is a warning if it cannot be read, but not if there is none
    var info: c.struct_stat = undefined;
    if (c.stat(path, &info) < 0) return null;
    const shared = proplist.readFile(path) orelse return null;
    defer shared.release();
    if (shared.value != .dictionary) return null;
    const own = all.copy();
    own.subtract(shared, true);
    return own;
}
