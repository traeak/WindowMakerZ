//! Functions for the strings of C code. The strings they return have to be freed.

const std = @import("std");
const cast = @import("cast").cast;
const common = @import("common.zig");
const memory = @import("memory.zig");
const gpa = common.gpa;
const oom = common.oom;
const span = std.mem.span;

pub fn dupe(text: []const u8) [:0]u8 {
    return gpa.dupeSentinel(u8, text, 0) catch oom();
}

export fn wstrdup(text: [*:0]const u8) [*:0]u8 {
    return dupe(span(text));
}

/// At most `len` bytes of the string.
export fn wstrndup(text: [*:0]const u8, len: usize) [*:0]u8 {
    return dupe(text[0 .. std.mem.findScalar(u8, text[0..len], 0) orelse len]);
}

export fn wstrconcat(first: ?[*:0]const u8, second: ?[*:0]const u8) ?[*:0]u8 {
    if (first == null and second == null) return null;
    const parts = [_][]const u8{ if (first) |s| span(s) else "", if (second) |s| span(s) else "" };
    return std.mem.concatWithSentinel(gpa, u8, &parts, 0) catch oom();
}

/// Appends to a string from malloc(), which may move.
export fn wstrappend(text_or_null: ?[*:0]u8, suffix_or_null: ?[*:0]const u8) ?[*:0]u8 {
    const suffix = span(suffix_or_null orelse return text_or_null);
    if (suffix.len == 0) return text_or_null;
    const text = text_or_null orelse return dupe(suffix);
    const old = span(text);
    const new = gpa.realloc(old, old.len + suffix.len + 1) catch oom();
    @memcpy(new[old.len..][0..suffix.len], suffix);
    new[new.len - 1] = 0;
    return new[0 .. new.len - 1 :0];
}

/// Copies as much as fits. Returns the length of the source.
export fn wstrlcpy(buffer: [*]u8, source: [*:0]const u8, size: usize) usize {
    const text = span(source);
    if (size > 0) {
        const len = @min(text.len, size - 1);
        @memmove(buffer[0..len], text[0..len]);
        buffer[len] = 0;
    }
    return text.len;
}

/// Appends as much as fits. Returns the length that the result should have.
export fn wstrlcat(buffer: [*]u8, source: [*:0]const u8, size: usize) usize {
    const start = std.mem.findScalar(u8, buffer[0..size], 0) orelse size;
    return start + wstrlcpy(buffer + start, source, size - start);
}

export fn wtrimspace(text: ?[*:0]const u8) ?[*:0]u8 {
    return dupe(std.mem.trim(u8, span(text orelse return null), &std.ascii.whitespace));
}

/// Splits a command into words like a shell, but without expanding anything.
const Words = struct {
    rest: []const u8,

    /// The word is written to the buffer. It is only empty if it is quoted.
    fn next(words: *Words, buffer: *std.ArrayList(u8)) ?[]const u8 {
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

/// Free the words with wtokenfree().
export fn wtokensplit(command: [*:0]const u8, argv: *?[*][*:0]u8, argc: *c_int) void {
    var words: Words = .{ .rest = span(command) };
    var buffer: std.ArrayList(u8) = .empty;
    defer buffer.deinit(gpa);
    var list: std.ArrayList([*:0]u8) = .empty;
    while (words.next(&buffer)) |word| list.append(gpa, dupe(word)) catch oom();
    argc.* = cast(c_int, list.items.len);
    argv.* = if (list.items.len > 0) (list.toOwnedSlice(gpa) catch oom()).ptr else null;
}

export fn wtokenfree(words_or_null: ?[*][*:0]u8, count: c_int) void {
    const words = words_or_null orelse return;
    const list = words[0..cast(usize, count)];
    for (list) |word| gpa.free(span(word));
    gpa.free(list);
}

/// Quotes the words that contain blanks.
export fn wtokenjoin(words: [*]const ?[*:0]const u8, count: c_int) [*:0]u8 {
    var line: std.ArrayList(u8) = .empty;
    for (words[0..cast(usize, count)], 0..) |item, i| {
        const word = span(item orelse continue);
        if (word.len == 0) continue;
        const quote = if (std.mem.findAny(u8, word, " \t") != null) "\"" else "";
        line.print(gpa, "{s}{s}{s}{s}", .{ if (i > 0) " " else "", quote, word, quote }) catch oom();
    }
    return line.toOwnedSliceSentinel(gpa, 0) catch oom();
}

/// More than ten minutes must be a mistake, and does not wait at all.
export fn wusleep(microseconds: c_uint) void {
    if (microseconds > 10 * std.time.us_per_min) return;
    common.io.sleep(.fromMicroseconds(microseconds), .awake) catch {};
}

const testing = std.testing;

fn expectWords(command: [*:0]const u8, expected: []const []const u8) !void {
    var argv: ?[*][*:0]u8 = undefined;
    var argc: c_int = undefined;
    wtokensplit(command, &argv, &argc);
    defer wtokenfree(argv, argc);
    try testing.expectEqual(expected.len, cast(usize, argc));
    for (expected, 0..) |word, i| try testing.expectEqualStrings(word, span(argv.?[i]));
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

test "join" {
    const words = [_]?[*:0]const u8{ "xterm", null, "", "a b", "c" };
    const line = span(wtokenjoin(&words, words.len));
    defer gpa.free(line);
    try testing.expectEqualStrings("xterm \"a b\" c", line);
}

test "copy and append" {
    var buffer: [6]u8 = undefined;
    try testing.expectEqual(3, wstrlcpy(&buffer, "abc", buffer.len));
    try testing.expectEqual(7, wstrlcat(&buffer, "defg", buffer.len));
    try testing.expectEqualStrings("abcde", buffer[0..5 :0]);
    try testing.expectEqual(9, wstrlcat(&buffer, "xyz", 6) + 1);
    try testing.expectEqual(3 + 2, wstrlcat(&buffer, "xyz", 2));

    const both = wstrappend(wstrappend(null, "one"), " two").?;
    defer gpa.free(span(both));
    try testing.expectEqualStrings("one two", span(both));
    const trimmed = span(wtrimspace(" \n a b\t").?);
    defer gpa.free(trimmed);
    try testing.expectEqualStrings("a b", trimmed);
    const some = span(wstrndup("abcdef", 2));
    defer gpa.free(some);
    try testing.expectEqualStrings("ab", some);
}
