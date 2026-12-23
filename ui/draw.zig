//! What several widgets need to draw themselves.

const std = @import("std");
const render = @import("render");
const Canvas = render.Canvas;
const Color = render.Color;
const Font = render.Font;
const Rect = render.Rect;

pub const colors = struct {
    pub const black: Color = .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 };
    pub const dark_gray: Color = .{ .red = 0x51, .green = 0x55, .blue = 0x51, .alpha = 255 };
    pub const gray: Color = .{ .red = 0xae, .green = 0xaa, .blue = 0xae, .alpha = 255 };
    pub const white: Color = .{ .red = 255, .green = 255, .blue = 255, .alpha = 255 };
};

/// What the edge of a widget looks like.
pub const Relief = enum { flat, simple, raised, sunken, pushed, groove };

pub fn drawRelief(canvas: Canvas, r: Rect, relief: Relief) void {
    const black = colors.black;
    const dark = colors.dark_gray;
    const light = colors.gray;
    const white = colors.white;
    // The outer and the inner line at the upper left, then at the lower right
    const outer, const inner, const lower_outer, const lower_inner = switch (relief) {
        .flat => return,
        .simple => .{ black, null, black, null },
        .raised => .{ white, null, black, dark },
        .sunken => .{ dark, black, white, light },
        .pushed => .{ black, null, white, null },
        .groove => .{ dark, white, white, dark },
    };
    const right = r.x + r.w - 1;
    const bottom = r.y + r.h - 1;
    canvas.line(r.x, r.y, right, r.y, outer);
    if (r.w > 2) if (@as(?Color, inner)) |color| canvas.line(r.x + 1, r.y + 1, right - 2, r.y + 1, color);
    canvas.line(r.x, r.y, r.x, bottom, outer);
    if (r.h > 2) if (@as(?Color, inner)) |color| canvas.line(r.x + 1, r.y + 1, r.x + 1, bottom - 2, color);
    canvas.line(r.x, bottom, right, bottom, lower_outer);
    if (r.w > 2) if (@as(?Color, lower_inner)) |color| canvas.line(r.x + 1, bottom - 1, right - 1, bottom - 1, color);
    canvas.line(right, r.y, right, bottom, lower_outer);
    if (r.h > 2) if (@as(?Color, lower_inner)) |color| canvas.line(right - 1, r.y + 1, right - 1, bottom - 1, color);
}

pub const Align = enum { left, center, right };

/// Splits a text into the lines that fit into a width. The spaces between two of
/// them belong to the first one.
pub const Lines = struct {
    font: *Font,
    rest: []const u8,
    /// Without it, only at the ends of lines in the text.
    width: ?i32,

    pub fn next(lines: *Lines) ?[]const u8 {
        if (lines.rest.len == 0) return null;
        const n = lines.fitting();
        const line = lines.rest[0..n];
        const skip: usize = if (n < lines.rest.len and lines.rest[n] == '\n') 1 else 0;
        lines.rest = lines.rest[n + skip ..];
        return line;
    }

    fn fitting(lines: *const Lines) usize {
        const end = std.mem.findScalar(u8, lines.rest, '\n') orelse lines.rest.len;
        const width = lines.width orelse return end;
        const text = lines.rest[0..end];
        if (lines.font.width(text) <= width) return end;

        // As many words as possible
        var words: usize = 0;
        while (true) {
            const next_words = nextWord(text, words);
            if (next_words >= end or lines.font.width(text[0..next_words]) > width) break;
            words = next_words;
        }
        if (words > 0) {
            // The next one may fit without the spaces behind it
            const word_end = std.mem.findAnyPos(u8, text, words, spaces) orelse end;
            return if (lines.font.width(text[0..word_end]) <= width) nextWord(text, words) else words;
        }
        // A part of a single word, but always something
        var n = characterAfter(text, 0);
        while (n < end) {
            const longer = characterAfter(text, n);
            if (lines.font.width(text[0..longer]) > width) break;
            n = longer;
        }
        return n;
    }

    const spaces = " \t\r";

    fn nextWord(text: []const u8, from: usize) usize {
        const space = std.mem.findAnyPos(u8, text, from, spaces) orelse return text.len;
        return std.mem.findNonePos(u8, text, space, spaces) orelse text.len;
    }
};

/// Where the character after the one at this place starts.
pub fn characterAfter(text: []const u8, place: usize) usize {
    var i = @min(place + 1, text.len);
    while (i < text.len and text[i] & 0xc0 == 0x80) i += 1;
    return i;
}

/// Where the character before this place starts.
pub fn characterBefore(text: []const u8, place: usize) usize {
    var i = place -| 1;
    while (i > 0 and text[i] & 0xc0 == 0x80) i -= 1;
    return i;
}

pub const Text = struct {
    string: []const u8,
    font: *Font,
    color: Color = colors.black,
    alignment: Align = .left,
    wrap: bool = false,

    fn lines(text: Text, width: i32) Lines {
        return .{ .font = text.font, .rest = text.string, .width = if (text.wrap) width else null };
    }

    /// Centered vertically.
    pub fn draw(text: Text, canvas: Canvas, r: Rect) void {
        var height: i32 = 0;
        var measured = text.lines(r.w);
        while (measured.next()) |_| height += text.font.height;
        var y = r.y + @divTrunc(r.h - height, 2);
        var drawn = text.lines(r.w);
        while (drawn.next()) |line| : (y += text.font.height) {
            const x = switch (text.alignment) {
                .left => r.x,
                .center => r.x + @divTrunc(r.w - text.font.width(line), 2),
                .right => r.x + r.w - text.font.width(line),
            };
            canvas.text(text.font, x, y, line, text.color);
        }
    }
};

const testing = std.testing;

fn expectLines(font: *Font, width: ?i32, text: []const u8, expected: []const []const u8) !void {
    var lines: Lines = .{ .font = font, .rest = text, .width = width };
    for (expected) |line| try testing.expectEqualStrings(line, lines.next() orelse return error.TooFewLines);
    try testing.expectEqual(null, lines.next());
}

test Lines {
    const font = try Font.open("monospace:pixelsize=12");
    defer font.close();
    const m = font.width("m");
    try expectLines(font, null, "one two\n\nthree", &.{ "one two", "", "three" });
    try expectLines(font, 100 * m, "one two\nthree", &.{ "one two", "three" });
    try expectLines(font, 9 * m, "one two three", &.{ "one two ", "three" });
    try expectLines(font, 7 * m, "one two three", &.{ "one two ", "three" });
    // Words that are too long are split, but not their characters
    try expectLines(font, 3 * m, "\xc3\xa4\xc3\xb6\xc3\xbcab", &.{ "\xc3\xa4\xc3\xb6\xc3\xbc", "ab" });
    // Never without progress
    try expectLines(font, 0, "ab", &.{ "a", "b" });
}

test characterBefore {
    const text = "a\xc3\xa4\xe2\x82\xac";
    try testing.expectEqual(1, characterAfter(text, 0));
    try testing.expectEqual(3, characterAfter(text, 1));
    try testing.expectEqual(6, characterAfter(text, 3));
    try testing.expectEqual(6, characterAfter(text, 6));
    try testing.expectEqual(3, characterBefore(text, 6));
    try testing.expectEqual(1, characterBefore(text, 3));
    try testing.expectEqual(0, characterBefore(text, 0));
}
