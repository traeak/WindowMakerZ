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

/// Words splits it into the same words again. The caller frees it.
pub fn join(words: []const []const u8) [:0]u8 {
    var line: std.ArrayList(u8) = .empty;
    for (words, 0..) |word, i| {
        if (i > 0) line.append(gpa, ' ') catch oom();
        append(&line, word) catch oom();
    }
    return line.toOwnedSliceSentinel(gpa, 0) catch oom();
}

/// A quote stands in quotes of the other kind. A backslash protects a percent sign, which the
/// dock would replace together with the letter after it.
fn append(line: *std.ArrayList(u8), word: []const u8) error{OutOfMemory}!void {
    const has_double = std.mem.findScalar(u8, word, '"') != null;
    const has_single = std.mem.findScalar(u8, word, '\'') != null;
    const usual: u8 = if (has_double and !has_single) '\'' else '"';
    var open: ?u8 = null;
    if (word.len == 0 or has_double or has_single or std.mem.findAny(u8, word, " \t") != null) {
        open = usual;
        try line.append(gpa, usual);
    }
    for (word) |character| {
        const needed: ?u8 = switch (character) {
            '"' => '\'',
            '\'' => '"',
            else => open,
        };
        if (needed != open) try line.appendSlice(gpa, &.{ open.?, needed.? });
        open = needed;
        if (character == '\\' or character == '%') try line.append(gpa, '\\');
        try line.append(gpa, character);
    }
    if (open) |quote| try line.append(gpa, quote);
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

fn expectJoined(line: []const u8, words: []const []const u8) !void {
    const joined = join(words);
    defer gpa.free(joined);
    try testing.expectEqualStrings(line, joined);
    try expectWords(joined, words);
}

test join {
    try expectJoined("", &.{});
    try expectJoined("xterm \"a b\" c", &.{ "xterm", "a b", "c" });
    try expectJoined("a \"\" \"\" b \"\"", &.{ "a", "", "", "b", "" });
    try expectJoined("'C \"d' \"it's\" x\\\\y \"\\\\ \"", &.{ "C \"d", "it's", "x\\y", "\\ " });
    try expectJoined("date +\\%s \"100\\% \"", &.{ "date", "+%s", "100% " });
    try expectJoined("\"it's \"'\"so\"' \"\t\"", &.{ "it's \"so\"", "\t" });
}

test "join and split random words" {
    var generator: std.Random.DefaultPrng = .init(1);
    const random = generator.random();
    const characters = "ab \t\"'\\%\n$\xc3";
    for (0..2000) |_| {
        var letters: [6][5]u8 = undefined;
        var words: [6][]const u8 = undefined;
        for (&words, &letters) |*word, *space| {
            for (space) |*letter| letter.* = characters[random.uintLessThan(usize, characters.len)];
            word.* = space[0..random.uintAtMost(usize, space.len)];
        }
        const some = words[0..random.uintAtMost(usize, words.len)];
        const joined = join(some);
        defer gpa.free(joined);
        try expectWords(joined, some);
    }
}
