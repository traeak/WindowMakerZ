//! Commands as lists of words.

const std = @import("std");
const common = @import("common.zig");
const gpa = common.gpa;
const oom = common.oom;

/// Splits a command into words like a shell, but without expanding anything.
pub const Words = struct {
    rest: []const u8,

    /// The word is written to the buffer. It is only empty if it is quoted.
    pub fn next(words: *Words, buffer: *std.ArrayList(u8)) ?[]const u8 {
        buffer.clearRetainingCapacity();
        const line = std.mem.trimStart(u8, words.rest, " \t");
        words.rest = "";
        var quote: ?u8 = null;
        var quoted = false;
        var i: usize = 0;
        while (i < line.len) : (i += 1) {
            switch (line[i]) {
                '\\' => {
                    i += 1;
                    if (i == line.len) break;
                },
                '"', '\'' => |c| if (quote == null) {
                    quote = c;
                    quoted = true;
                    continue;
                } else if (quote == c) {
                    quote = null;
                    continue;
                },
                ' ', '\t' => if (quote == null) {
                    words.rest = line[i + 1 ..];
                    break;
                },
                else => {},
            }
            buffer.append(gpa, line[i]) catch oom();
        }
        return if (buffer.items.len > 0 or quoted) buffer.items else null;
    }
};

/// Quotes the words that contain blanks. The caller frees it.
pub fn join(words: []const []const u8) [:0]u8 {
    var line: std.ArrayList(u8) = .empty;
    for (words, 0..) |word, i| {
        if (word.len == 0) continue;
        const quote = if (std.mem.findAny(u8, word, " \t") != null) "\"" else "";
        line.print(gpa, "{s}{s}{s}{s}", .{ if (i > 0) " " else "", quote, word, quote }) catch oom();
    }
    return line.toOwnedSliceSentinel(gpa, 0) catch oom();
}
