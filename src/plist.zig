//! Shorter ways to use the property lists of lib/base.

const std = @import("std");
const common = @import("common.zig");
const defaults = @import("defaults.zig");
const screens = @import("screen.zig");
const paths = @import("base").paths;
const proplist = @import("base").proplist;
pub const PropList = proplist.PropList;
const c = common.c;

// Some C structures have property lists. These are the same with another type.

pub fn of(list: ?*PropList) ?*PropList {
    return @ptrCast(@alignCast(list));
}

pub fn forC(list: ?*PropList) ?*PropList {
    return @ptrCast(list);
}

/// What the last session has left. Null before it is read.
pub fn sessionOf(screen: *const screens.Screen) ?*PropList {
    return of(screen.session_state);
}

pub fn newDictionary() *PropList {
    return .create(.{ .dictionary = .empty });
}

pub fn newArray() *PropList {
    return .create(.{ .array = .empty });
}

/// The dictionary takes over the reference of the caller.
pub fn put(dictionary: *PropList, name: []const u8, value: *PropList) void {
    defer value.release();
    dictionary.set(name, value);
}

/// Not if there is no text.
pub fn putText(dictionary: *PropList, name: []const u8, maybe: ?[*:0]const u8) void {
    put(dictionary, name, .createString(std.mem.span(maybe orelse return)));
}

pub fn putBool(dictionary: *PropList, name: []const u8, yes: bool) void {
    putText(dictionary, name, if (yes) "Yes" else "No");
}

pub fn getText(dictionary: *const PropList, name: [:0]const u8) ?[:0]const u8 {
    return (dictionary.get(name) orelse return null).text();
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
pub fn save(domain: *const defaults.Domain) void {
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
