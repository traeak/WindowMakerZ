//! Leaves out the middle of a text that is too long. Knows nothing about fonts.

const std = @import("std");
const Allocator = std.mem.Allocator;

const gap = "...";

/// Keeps the first word if it fits, and as much of the end as possible. `font` has a
/// function `width` for texts. The result may still be too long, if there is no room at all.
pub fn shorten(gpa: Allocator, text: []const u8, longest: i64, font: anytype) Allocator.Error![:0]u8 {
    if (font.width(text) <= longest) return gpa.dupeSentinel(u8, text, 0);

    var first: []const u8 = "";
    var rest = text;
    var room = longest - @as(i64, font.width(gap));
    if (std.mem.findScalar(u8, text, ' ') orelse std.mem.findScalar(u8, text, ':')) |end| {
        const w: i64 = font.width(text[0..end]);
        if (w <= longest) {
            first = text[0..end];
            rest = text[end + 1 ..];
            room -= w;
        }
    }
    return std.fmt.allocPrintSentinel(gpa, "{s}{s}{s}", .{ first, gap, ending(rest, room, font) }, 0);
}

fn ending(text: []const u8, room: i64, font: anytype) []const u8 {
    // The lengths of one that fits, and of one that does not
    var fits: usize = 0;
    var too_long = text.len;
    var length = too_long / 2;
    while (too_long > fits) {
        const tried = length;
        const start = startOfCharacter(text, text.len - length);
        length = text.len - start;
        const w: i64 = font.width(text[start..]);
        if (w > room) too_long = length else fits = length;
        if (w == room) break;
        length = fits + (too_long - fits) / 2;
        // Characters can have more than one byte
        if (length == tried or too_long - fits <= 1) break;
    }
    return text[text.len - fits ..];
}

/// In UTF-8, the one at the position or before.
fn startOfCharacter(text: []const u8, position: usize) usize {
    var start = position;
    while (start > 0 and start < text.len and text[start] & 0xc0 == 0x80) start -= 1;
    return start;
}

const Ruler = struct {
    /// As wide as the number of characters.
    fn width(_: Ruler, text: []const u8) i32 {
        var count: i32 = 0;
        for (text) |byte| count += @intFromBool(byte & 0xc0 != 0x80);
        return count;
    }
};

fn expectShortened(expected: []const u8, text: []const u8, longest: i64) !void {
    const result = try shorten(std.testing.allocator, text, longest, Ruler{});
    defer std.testing.allocator.free(result);
    try std.testing.expectEqualStrings(expected, result);
}

test shorten {
    try expectShortened("short", "short", 5);
    try expectShortened("one...three", "one two three", 11);
    try expectShortened("...6789", "0123456789", 7);
    try expectShortened("...", "0123456789", -4);
    try expectShortened("...\u{e4}\u{f6}\u{fc}", "\u{e4}\u{f6}\u{fc}\u{e4}\u{f6}\u{fc}\u{e4}\u{f6}\u{fc}", 6);
}
