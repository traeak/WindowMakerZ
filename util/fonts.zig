//! Older styles have the long names of the fonts of the X server, such as
//! "-*-helvetica-bold-r-normal-*-12-*-*-*-*-*-*-*".

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;

const default = "sans serif:pixelsize=12";

/// The settings that are fonts
pub const names = [_][:0]const u8{ "IconTitleFont", "ClipTitleFont", "LargeDisplayFont", "MenuTextFont", "MenuTitleFont", "WindowTitleFont" };

/// Returns nothing if the font does not have such a name. Free it. Languages with characters of
/// many bytes needed a font set, and get the default family for it.
pub fn converted(font: [:0]const u8, keep_old_name: bool) ?[:0]u8 {
    if (!std.mem.startsWith(u8, font, "-")) return null;
    return convert(font, if (c.longestCharacter() < 2) null else "sans serif", keep_old_name) catch common.oom();
}

fn convert(font: []const u8, wanted_family: ?[]const u8, keep_old_name: bool) error{OutOfMemory}![:0]u8 {
    const parts: Parts = .of(font);
    if (std.mem.countScalar(u8, font, '-') != Parts.count) return gpa.dupeSentinel(u8, default, 0);
    const family = wanted_family orelse family: {
        const family = parts.get(.family);
        if (isAny(family)) return gpa.dupeSentinel(u8, default, 0);
        break :family family[0..@min(family.len, 63)];
    };
    const pixels = parts.number(.pixels);
    const points = parts.number(.points);

    var name: std.ArrayList(u8) = .empty;
    errdefer name.deinit(gpa);
    try name.appendSlice(gpa, family);
    // They are tenths
    if (points > 0 and pixels <= 0) try name.print(gpa, "-{d}", .{@divTrunc(points, 10)});
    const weight = parts.get(.weight);
    if (!isAny(weight) and !isNormal(weight)) try name.print(gpa, ":{s}", .{weight[0..@min(weight.len, 30)]});
    if (std.mem.startsWith(u8, parts.get(.slant), "i")) try name.appendSlice(gpa, ":italic");
    if (std.mem.startsWith(u8, parts.get(.slant), "o")) try name.appendSlice(gpa, ":oblique");
    if (pixels > 0) {
        try name.print(gpa, ":pixelsize={d}", .{pixels});
    } else if (points <= 0) try name.appendSlice(gpa, ":pixelsize=12");
    if (keep_old_name) try name.print(gpa, ":xlfd={s}", .{font});
    return name.toOwnedSliceSentinel(gpa, 0);
}

fn isAny(part: []const u8) bool {
    return part.len == 0 or part[0] == '*';
}

fn isNormal(weight: []const u8) bool {
    for ([_][]const u8{ "medium", "normal", "regular" }) |name| if (std.mem.eql(u8, name, weight)) return true;
    return false;
}

const Parts = struct {
    all: [count][]const u8 = @splat(""),

    const count = 14;
    const Name = enum(u8) { family = 1, weight = 2, slant = 3, pixels = 6, points = 7 };

    fn of(font: []const u8) Parts {
        var parts: Parts = .{};
        var it = std.mem.splitAny(u8, font[1..], "-,");
        for (&parts.all) |*part| part.* = it.next() orelse break;
        return parts;
    }

    fn get(parts: *const Parts, name: Name) []const u8 {
        return parts.all[@backingInt(name)];
    }

    /// It is -1 if there is none.
    fn number(parts: *const Parts, name: Name) c_int {
        const part = parts.get(name);
        var text: [32]u8 = @splat(0);
        if (isAny(part) or part.len >= text.len) return -1;
        @memcpy(text[0..part.len], part);
        return @truncate(c.strtol(&text, null, 10));
    }
};

fn expect(wanted: []const u8, font: []const u8, family: ?[]const u8, keep: bool) !void {
    const name = try convert(font, family, keep);
    defer gpa.free(name);
    try std.testing.expectEqualStrings(wanted, name);
}

test convert {
    try expect("helvetica:bold:pixelsize=12", "-*-helvetica-bold-r-normal-*-12-*-*-*-*-*-*-*", null, false);
    try expect("sans serif:bold:pixelsize=12", "-*-helvetica-bold-r-normal-*-12-*-*-*-*-*-*-*", "sans serif", false);
    try expect("lucida-8:italic", "-*-lucida-medium-i-normal-*-*-80-*-*-*-*-*-*", null, false);
    try expect("lucida:oblique:pixelsize=10", "-*-lucida-regular-o-normal-*-10-80-*-*-*-*-*-*", null, false);
    try expect("a:pixelsize=12", "-*-a-*-*-*-*-*-*-*-*-*-*-*-*", null, false);
    try expect("times:xxxxxx:pixelsize=12:xlfd=-x-times-xxxxxx-r-*-*-*-*-*-*-*-*-*-*", "-x-times-xxxxxx-r-*-*-*-*-*-*-*-*-*-*", null, true);
}

test "fonts without a usable name" {
    try expect(default, "-*-*-bold-r-normal-*-12-*-*-*-*-*-*-*", null, true);
    try expect(default, "-a-b-c", "sans serif", true);
    try expect(default, "--------------", null, false);
    try expect("sans serif:pixelsize=12", "--------------", "sans serif", false);
}

test "long parts and odd numbers" {
    const n: [90]u8 = @splat('n');
    const w: [60]u8 = @splat('w');
    const nines: [40]u8 = @splat('9');
    try expect(n[0..63] ++ ":" ++ w[0..30] ++ ":pixelsize=1", "-*-" ++ n ++ "-" ++ w ++ "-r-*-*-1x-*-*-*-*-*-*-*", null, false);
    try expect("a:pixelsize=12", "-*-a-*-*-*-*-" ++ nines ++ "-*-*-*-*-*-*-*", null, false);
    try expect("a:pixelsize=1215752191", "-*-a-*-*-*-*-99999999999-*-*-*-*-*-*-*", null, false);
}
