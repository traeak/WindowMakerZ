//! The formats PBM, PGM and PPM: a short header and the plain pixels.

const std = @import("std");
const image_zig = @import("image.zig");
const Image = image_zig.Image;

pub const Error = error{ OutOfMemory, BadImage };

const Reader = struct {
    text: []const u8,

    /// Also skips comments, they go to the end of the line.
    fn skipSpace(reader: *Reader) void {
        while (reader.text.len > 0) {
            if (reader.text[0] == '#') {
                const end = std.mem.findAny(u8, reader.text, "\r\n") orelse reader.text.len;
                reader.text = reader.text[end..];
            } else if (std.ascii.isWhitespace(reader.text[0])) {
                reader.text = reader.text[1..];
            } else return;
        }
    }

    fn number(reader: *Reader) error{BadImage}!u32 {
        reader.skipSpace();
        var len: usize = 0;
        while (len < reader.text.len and std.ascii.isDigit(reader.text[len])) len += 1;
        defer reader.text = reader.text[len..];
        return std.fmt.parseInt(u32, reader.text[0..len], 10) catch error.BadImage;
    }

    /// The digits of a bitmap do not need spaces between them.
    fn digit(reader: *Reader) error{BadImage}!u1 {
        reader.skipSpace();
        if (reader.text.len == 0) return error.BadImage;
        defer reader.text = reader.text[1..];
        return switch (reader.text[0]) {
            '0' => 0,
            '1' => 1,
            else => error.BadImage,
        };
    }

    /// There is a single white space before binary data.
    fn endHeader(reader: *Reader) error{BadImage}!void {
        if (reader.text.len == 0 or !std.ascii.isWhitespace(reader.text[0])) return error.BadImage;
        reader.text = reader.text[if (std.mem.startsWith(u8, reader.text, "\r\n")) 2 else 1..];
    }

    fn take(reader: *Reader, len: usize) error{BadImage}![]const u8 {
        if (reader.text.len < len) return error.BadImage;
        defer reader.text = reader.text[len..];
        return reader.text[0..len];
    }
};

pub fn load(text: []const u8) Error!*Image {
    if (text.len < 2 or text[0] != 'P') return error.BadImage;
    const kind = text[1];
    if (kind < '1' or kind > '6') return error.BadImage;
    const binary = kind >= '4';
    const bitmap = kind == '1' or kind == '4';
    const colors: usize = if (kind == '3' or kind == '6') 3 else 1;

    var reader: Reader = .{ .text = text[2..] };
    const width = try reader.number();
    const height = try reader.number();
    const max = if (bitmap) 1 else try reader.number();
    if (width == 0 or height == 0 or max == 0 or max > 65535) return error.BadImage;
    if (binary) try reader.endHeader();

    const image = try Image.create(width, height, .rgb);
    errdefer image.release();
    for (0..height) |y| {
        const row: [][3]u8 = @ptrCast(image.row(y));
        if (bitmap) {
            const bits = if (binary) try reader.take((width + 7) / 8) else "";
            for (row, 0..) |*pixel, x| {
                const black = if (binary) bits[x / 8] << @intCast(x % 8) & 0x80 != 0 else try reader.digit() == 1;
                pixel.* = @splat(if (black) 0 else 255);
            }
            continue;
        }
        const size: usize = if (max > 255) 2 else 1;
        const samples = if (binary) try reader.take(width * colors * size) else "";
        for (row, 0..) |*pixel, x| {
            for (pixel[0..colors], x * colors..) |*c, i| {
                const value = if (!binary)
                    try reader.number()
                else if (size == 2)
                    std.mem.readInt(u16, samples[i * 2 ..][0..2], .big)
                else
                    samples[i];
                if (value > max) return error.BadImage;
                c.* = @intCast(value * 255 / max);
            }
            if (colors == 1) pixel.* = @splat(pixel[0]);
        }
    }
    return image;
}

const testing = std.testing;

fn expectPixels(expected: []const u8, text: []const u8) !void {
    const image = try load(text);
    defer image.release();
    try testing.expectEqualSlices(u8, expected, image.bytes());
}

test "all kinds" {
    try expectPixels(&.{ 0, 0, 0, 255, 255, 255 }, "P1 2 1 10");
    try expectPixels(&.{ 0, 0, 0, 255, 255, 255 }, "P1\n# a comment\n2 1\n1 0\n");
    try expectPixels(&.{ 0, 0, 0, 127, 127, 127 }, "P2 2 1 4 0 2");
    try expectPixels(&.{ 255, 0, 51 }, "P3 1 1\n5 # five\n5 0 1");
    try expectPixels(&.{ 255, 255, 255, 0, 0, 0 }, "P4 2 1\n\x40");
    try expectPixels(&.{ '\n', '\n', '\n' }, "P5\n1 1\n255\n\n");
    try expectPixels(&.{ 1, 2, 3 }, "P6\r\n1 1\r\n255\r\n\x01\x02\x03");
    try expectPixels(&.{ 255, 127, 0 }, "P6 1 1 65535 \xff\xff\x80\x00\x00\x00");
}

test "broken files" {
    for ([_][]const u8{
        "",                          "P",             "P7 1 1 1 1",     "P1",
        "P1 1",                      "P1 1 1",        "P1 1 1 2",       "P1 0 1 1",
        "P2 1 1 0 0",                "P2 1 1 5 6",    "P2 1 1 70000 6", "P2 -1 1 5 5",
        "P3 1 1 5 1 1",              "P4 9 1 a",      "P5 1 1 255",     "P5 2 1 255 a",
        "P5 99999999999999 1 255 a", "P6 1 1 255 ab", "P6 1 1 #",       "P5 1 1 100 \xff",
    }) |text| try testing.expectError(error.BadImage, load(text));
}
