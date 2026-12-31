//! The addresses of files, as programs give them to each other: file:///a%20b

const std = @import("std");

/// The path in file:///path, file://computer/path or file:/path. It is still encoded.
pub fn encodedPath(uri: []const u8) ?[]const u8 {
    if (!std.ascii.startsWithIgnoreCase(uri, "file:")) return null;
    const rest = uri["file:".len..];
    if (std.mem.startsWith(u8, rest, "//")) return rest[std.mem.findScalarPos(u8, rest, 2, '/') orelse return null ..];
    return if (std.mem.startsWith(u8, rest, "/")) rest else null;
}

/// Stops to decode at the first mistake.
pub fn decode(gpa: std.mem.Allocator, encoded: []const u8) ![:0]u8 {
    var result: std.ArrayList(u8) = .empty;
    errdefer result.deinit(gpa);
    var rest = encoded;
    while (std.mem.findScalar(u8, rest, '%')) |start| {
        if (rest.len - start < 3) break;
        const byte = std.fmt.parseInt(u8, rest[start + 1 ..][0..2], 16) catch break;
        try result.appendSlice(gpa, rest[0..start]);
        // No path has this
        if (byte == 0) return result.toOwnedSliceSentinel(gpa, 0);
        try result.append(gpa, byte);
        rest = rest[start + 3 ..];
    }
    try result.appendSlice(gpa, rest);
    return result.toOwnedSliceSentinel(gpa, 0);
}

pub fn ofPath(gpa: std.mem.Allocator, path: []const u8) ![]u8 {
    var result: std.ArrayList(u8) = .empty;
    errdefer result.deinit(gpa);
    try result.appendSlice(gpa, "file://");
    for (path) |byte| switch (byte) {
        'a'...'z', 'A'...'Z', '0'...'9', '/', '-', '.', '_', '~' => try result.append(gpa, byte),
        else => try result.print(gpa, "%{X:0>2}", .{byte}),
    };
    return result.toOwnedSlice(gpa);
}

test encodedPath {
    const cases = [_]struct { []const u8, ?[]const u8 }{
        .{ "file:///a/b", "/a/b" },
        .{ "FILE://computer/a", "/a" },
        .{ "file:/a", "/a" },
        .{ "file://computer", null },
        .{ "file:a", null },
        .{ "http://a/b", null },
        .{ "/a", null },
        .{ "", null },
    };
    for (cases) |case| {
        const uri, const path = case;
        if (path) |expected| {
            try std.testing.expectEqualStrings(expected, encodedPath(uri).?);
        } else try std.testing.expectEqual(null, encodedPath(uri));
    }
}

test decode {
    const cases = [_][2][]const u8{
        .{ "/a%20b", "/a b" },
        .{ "%2541%c3%BC", "%41ü" },
        .{ "a%", "a%" },
        .{ "a%4", "a%4" },
        .{ "a%41", "aA" },
        .{ "%zz%41", "%zz%41" },
        .{ "a%00b", "a" },
        .{ "", "" },
    };
    for (cases) |case| {
        const result = try decode(std.testing.allocator, case[0]);
        defer std.testing.allocator.free(result);
        try std.testing.expectEqualStrings(case[1], result);
    }
}

test ofPath {
    const result = try ofPath(std.testing.allocator, "/a%41 b#ü.png");
    defer std.testing.allocator.free(result);
    try std.testing.expectEqualStrings("file:///a%2541%20b%23%C3%BC.png", result);
}
