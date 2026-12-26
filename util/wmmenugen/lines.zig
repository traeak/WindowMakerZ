//! The lines of a file with programs.

const std = @import("std");

const blanks = " \t\r\x0b\x0c";

pub const Lines = struct {
    rest: std.mem.SplitIterator(u8, .scalar),

    pub fn of(text: []const u8) Lines {
        return .{ .rest = std.mem.splitScalar(u8, text, '\n') };
    }

    /// Without the blanks at its start. Leaves out comments and empty lines.
    pub fn next(lines: *Lines) ?[]const u8 {
        while (lines.rest.next()) |whole| {
            const end = std.mem.findAny(u8, whole, "\r\x00") orelse whole.len;
            const line = skipBlanks(whole[0..end]);
            if (line.len > 0 and line[0] != '#') return line;
        }
        return null;
    }
};

pub fn skipBlanks(text: []const u8) []const u8 {
    return std.mem.trimStart(u8, text, blanks);
}

/// Up to the first blank, or all of it.
pub fn firstWord(text: []const u8) []const u8 {
    return text[0 .. std.mem.findAny(u8, text, blanks) orelse text.len];
}

test Lines {
    var lines: Lines = .of("a\r\n\n  # c\n \t b c \n   \n\r\nlast");
    try std.testing.expectEqualStrings("a", lines.next().?);
    try std.testing.expectEqualStrings("b c ", lines.next().?);
    try std.testing.expectEqualStrings("last", lines.next().?);
    try std.testing.expectEqual(null, lines.next());
}
