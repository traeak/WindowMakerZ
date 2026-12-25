//! The two parts of WM_CLASS as one text: "instance.Class". Knows nothing about X.

const std = @import("std");
const Allocator = std.mem.Allocator;
const expectEqualStrings = std.testing.expectEqualStrings;

/// Without the point if there is no class. Something has to be there.
pub fn join(gpa: Allocator, instance: ?[]const u8, class: ?[]const u8) Allocator.Error![:0]u8 {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    if (instance) |part| try escape(gpa, &text, part);
    if (class) |part| {
        try text.append(gpa, '.');
        try escape(gpa, &text, part);
    }
    return text.toOwnedSliceSentinel(gpa, 0);
}

fn escape(gpa: Allocator, text: *std.ArrayList(u8), part: []const u8) Allocator.Error!void {
    for (part) |character| {
        if (character == '\\' or character == '.') try text.append(gpa, '\\');
        try text.append(gpa, character);
    }
}

/// Null for a part that is missing or empty.
pub const Parts = struct { instance: ?[:0]u8, class: ?[:0]u8 };

/// Without a point it is only the instance.
pub fn split(gpa: Allocator, text: []const u8) Allocator.Error!Parts {
    var point: usize = 0;
    while (point < text.len and text[point] != '.') point += if (text[point] == '\\') 2 else 1;
    point = @min(point, text.len);

    const instance = if (point > 0) try unescape(gpa, text[0..point]) else null;
    errdefer if (instance) |part| gpa.free(part);
    return .{
        .instance = instance,
        .class = if (point + 1 < text.len) try unescape(gpa, text[point + 1 ..]) else null,
    };
}

fn unescape(gpa: Allocator, part: []const u8) Allocator.Error![:0]u8 {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    var i: usize = 0;
    while (i < part.len) : (i += 1) {
        if (part[i] == '\\') i += 1;
        if (i < part.len) try text.append(gpa, part[i]);
    }
    return text.toOwnedSliceSentinel(gpa, 0);
}

fn expectSplit(text: []const u8, instance: ?[]const u8, class: ?[]const u8) !void {
    const gpa = std.testing.allocator;
    const parts = try split(gpa, text);
    defer inline for (.{ parts.instance, parts.class }) |maybe| if (maybe) |part| gpa.free(part);
    try expectEqualStrings(instance orelse "(none)", parts.instance orelse "(none)");
    try expectEqualStrings(class orelse "(none)", parts.class orelse "(none)");
}

test "the parts come back" {
    const gpa = std.testing.allocator;
    for ([_][2]?[]const u8{
        .{ "xterm", "XTerm" },
        .{ "xterm", null },
        .{ null, "XTerm" },
        .{ "a.b", "C.d.e" },
        .{ "a\\b", "\\" },
        .{ ".", "\\." },
    }) |parts| {
        const text = try join(gpa, parts[0], parts[1]);
        defer gpa.free(text);
        try expectSplit(text, parts[0], parts[1]);
    }
}

test "texts that the user wrote" {
    try expectSplit("a.b.c", "a", "b.c");
    try expectSplit("a.", "a", null);
    try expectSplit(".", null, null);
    try expectSplit("a\\", "a", null);
    try expectSplit("a.b\\", "a", "b");
}
