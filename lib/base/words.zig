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

/// The words of a command as the arguments of a program, for execvp().
pub const Arguments = struct {
    list: [:null]?[*:0]const u8,

    pub fn of(command: []const u8) Arguments {
        var words: Words = .{ .rest = command };
        var buffer: std.ArrayList(u8) = .empty;
        defer buffer.deinit(gpa);
        var list: std.ArrayList(?[*:0]const u8) = .empty;
        while (words.next(&buffer)) |word| list.append(gpa, common.dupe(word)) catch oom();
        return .{ .list = list.toOwnedSliceSentinel(gpa, null) catch oom() };
    }

    pub fn free(arguments: Arguments) void {
        for (arguments.list) |word| gpa.free(std.mem.span(word.?));
        gpa.free(arguments.list);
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

const testing = std.testing;

fn expectWords(command: []const u8, expected: []const []const u8) !void {
    const arguments: Arguments = .of(command);
    defer arguments.free();
    try testing.expectEqual(expected.len, arguments.list.len);
    for (expected, arguments.list) |word, argument| try testing.expectEqualStrings(word, std.mem.span(argument.?));
}

test "commands" {
    try expectWords("", &.{});
    try expectWords(" \t ", &.{});
    try expectWords("  xterm\t-e  sh ", &.{ "xterm", "-e", "sh" });
    try expectWords("a \"b 'c\" 'd \"e' f\\ g h\"i j\"k", &.{ "a", "b 'c", "d \"e", "f g", "hi jk" });
    try expectWords("'it\\'s' \"\\\"\" \\\\", &.{ "it's", "\"", "\\" });
    try expectWords("open \"never closed", &.{ "open", "never closed" });
    try expectWords("end\\", &.{"end"});
    try expectWords("a '' b \"\"", &.{ "a", "", "b", "" });
}

test join {
    const line = join(&.{ "xterm", "", "a b", "c" });
    defer gpa.free(line);
    try testing.expectEqualStrings("xterm \"a b\" c", line);
}
