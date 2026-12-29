//! What the user has set for programs with widgets: in the file of the program, and in WMGLOBAL for all of them.

const std = @import("std");
const gpa = @import("base").gpa;
const paths = @import("base").paths;
const proplist = @import("base").proplist;
const PropList = proplist.PropList;

/// Either may be missing.
const Settings = struct {
    own: ?*PropList,
    global: ?*PropList,

    /// Something in the file of the program counts, even if it is of the wrong kind.
    fn object(from: Settings, name: [:0]const u8) ?*PropList {
        for ([_]?*PropList{ from.own, from.global }) |file| if (file) |dictionary| {
            if (dictionary.get(name)) |value| return value;
        };
        return null;
    }

    fn text(from: Settings, name: [:0]const u8) ?[:0]const u8 {
        return (from.object(name) orelse return null).text();
    }
};

/// They are not read again when the files change.
var known: ?Settings = null;

fn settings() Settings {
    if (known == null) known = .{ .own = read("WindowMaker"), .global = read("WMGLOBAL") };
    return known.?;
}

fn read(domain: []const u8) ?*PropList {
    const path = paths.ofDomain(domain);
    defer gpa.free(path);
    const file = proplist.readFile(path) orelse return null;
    if (file.value == .dictionary) return file;
    file.release();
    return null;
}

pub fn isSet(name: [:0]const u8) bool {
    return settings().object(name) != null;
}

/// Null if it is no text.
pub fn string(name: [:0]const u8) ?[:0]const u8 {
    return settings().text(name);
}

/// Zero if it is no number.
pub fn number(name: [:0]const u8) c_int {
    return numberIn(string(name) orelse return 0);
}

pub fn boolean(name: [:0]const u8) bool {
    return isYes(string(name) orelse return false);
}

/// The one at the beginning, as in C: 0x10 is 16 and 010 is 8.
fn numberIn(value: [:0]const u8) c_int {
    return @truncate(std.c.strtol(@ptrCast(value.ptr), null, 0));
}

fn isYes(value: [:0]const u8) bool {
    return numberIn(value) != 0 or std.ascii.eqlIgnoreCase(value, "YES") or std.ascii.eqlIgnoreCase(value, "Y");
}

const testing = std.testing;

test "numbers and booleans" {
    try testing.expectEqual(250, numberIn("250"));
    try testing.expectEqual(-3, numberIn(" -3 px"));
    try testing.expectEqual(16, numberIn("0x10"));
    try testing.expectEqual(8, numberIn("010"));
    try testing.expectEqual(0, numberIn("Sans"));
    for ([_][:0]const u8{ "YES", "yes", "Y", "1", "2x" }) |value| try testing.expect(isYes(value));
    for ([_][:0]const u8{ "NO", "", "0", "true?" }) |value| try testing.expect(!isYes(value));
}

test "the file of the program comes first" {
    const own = proplist.parseText(.plist, "{Font = Sans; List = (a);}", null).?;
    defer own.release();
    const global = proplist.parseText(.plist, "{Font = Serif; List = b; Size = 7;}", null).?;
    defer global.release();
    const both: Settings = .{ .own = own, .global = global };
    try testing.expectEqualStrings("Sans", both.text("Font").?);
    try testing.expectEqualStrings("7", both.text("Size").?);
    try testing.expectEqual(null, both.text("List"));
    try testing.expect(both.object("List") != null);
    try testing.expectEqual(null, both.object("Other"));
    const neither: Settings = .{ .own = null, .global = null };
    try testing.expectEqual(null, neither.object("Font"));
}
