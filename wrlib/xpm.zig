//! The XPM format: a piece of C code with strings for the size, the colors
//! and the rows of the image.

const std = @import("std");
const common = @import("common.zig");
const image_zig = @import("image.zig");
const Image = image_zig.Image;
const gpa = common.gpa;

pub const Error = error{ OutOfMemory, BadImage };

/// The strings of a file. Everything between them is ignored.
const Strings = struct {
    text: []const u8,

    fn next(strings: *Strings) ?[]const u8 {
        var rest = strings.text;
        while (std.mem.findAny(u8, rest, "\"/")) |start| {
            rest = rest[start..];
            if (rest[0] == '"') {
                const end = std.mem.findAnyPos(u8, rest, 1, "\"\n") orelse break;
                strings.text = rest[end + 1 ..];
                return rest[1..end];
            }
            if (std.mem.startsWith(u8, rest, "/*")) {
                rest = rest[(std.mem.findPos(u8, rest, 2, "*/") orelse break) + 2 ..];
            } else rest = rest[1..];
        }
        strings.text = "";
        return null;
    }
};

/// The strings of an image that was compiled into the program.
const Array = struct {
    data: [*]const ?[*:0]const u8,

    fn next(array: *Array) ?[]const u8 {
        const string = array.data[0] orelse return null;
        array.data += 1;
        return std.mem.span(string);
    }
};

/// Returns null for a transparent color.
fn parseColor(text: []const u8) error{BadImage}!?[3]u8 {
    if (std.ascii.eqlIgnoreCase(text, "none")) return null;
    // The only names that are common
    if (std.ascii.eqlIgnoreCase(text, "black")) return .{ 0, 0, 0 };
    if (std.ascii.eqlIgnoreCase(text, "white")) return .{ 255, 255, 255 };
    if (text.len < 4 or text[0] != '#' or (text.len - 1) % 3 != 0) return error.BadImage;
    const digits = (text.len - 1) / 3;
    if (digits > 4) return error.BadImage;
    var color: [3]u8 = undefined;
    for (&color, 0..) |*c, i| {
        const value = std.fmt.parseInt(u16, text[1 + i * digits ..][0..digits], 16) catch return error.BadImage;
        c.* = switch (digits) {
            1 => @intCast(value * 0x11),
            2 => @intCast(value),
            3 => @intCast(value >> 4),
            else => @intCast(value >> 8),
        };
    }
    return color;
}

/// A line has values for several kinds of screens. The one for color is
/// wanted, but others will do.
fn findColor(definition: []const u8) error{BadImage}!?[3]u8 {
    var words = std.mem.tokenizeAny(u8, definition, " \t");
    while (words.next()) |key| {
        const value = words.next() orelse break;
        if (std.mem.eql(u8, key, "c")) return parseColor(value);
    }
    words.reset();
    while (words.next()) |word| return parseColor(word) catch continue;
    return error.BadImage;
}

fn parse(strings: anytype) Error!*Image {
    var numbers: [4]usize = undefined;
    var words = std.mem.tokenizeAny(u8, strings.next() orelse return error.BadImage, " \t");
    for (&numbers) |*n| {
        n.* = std.fmt.parseInt(u16, words.next() orelse return error.BadImage, 10) catch return error.BadImage;
        if (n.* == 0) return error.BadImage;
    }
    const width, const height, const color_count, const symbol_len = numbers;
    if (symbol_len > 8) return error.BadImage;

    // The symbols belong to the strings
    var colors: std.StringHashMapUnmanaged(?[3]u8) = .empty;
    defer colors.deinit(gpa);
    try colors.ensureTotalCapacity(gpa, @intCast(color_count));
    var first: ?[3]u8 = null;
    var transparent = false;
    for (0..color_count) |i| {
        const line = strings.next() orelse return error.BadImage;
        if (line.len < symbol_len) return error.BadImage;
        const color = try findColor(line[symbol_len..]);
        if (color == null) transparent = true;
        if (i == 0) first = color;
        const entry = colors.getOrPutAssumeCapacity(line[0..symbol_len]);
        if (!entry.found_existing) entry.value_ptr.* = color;
    }

    const image = try Image.create(width, height, if (transparent) .rgba else .rgb);
    errdefer image.release();
    for (0..height) |y| {
        const line = strings.next() orelse return error.BadImage;
        for (0..width) |x| {
            // What is missing or unknown gets the first color
            const start = x * symbol_len;
            const color = if (start + symbol_len > line.len) first else colors.get(line[start..][0..symbol_len]) orelse first;
            const pixel = image.pixel(x, y);
            pixel[0..3].* = color orelse .{ 0, 0, 0 };
            if (transparent) pixel[3] = if (color == null) 0 else 255;
        }
    }
    return image;
}

pub fn load(text: []const u8) Error!*Image {
    var strings: Strings = .{ .text = text };
    return parse(&strings);
}

export fn RGetImageFromXPMData(_: *anyopaque, data: [*]const ?[*:0]const u8) ?*Image {
    var strings: Array = .{ .data = data };
    return parse(&strings) catch |e| common.failed(common.code(e));
}

/// Pixels that are more than half transparent are not in the file.
pub fn save(image: *const Image, w: *std.Io.Writer) error{ OutOfMemory, WriteFailed }!void {
    const n = image.channels();
    const all = image.bytes();
    var colors: std.AutoArrayHashMapUnmanaged([3]u8, void) = .empty;
    defer colors.deinit(gpa);
    var i: usize = 0;
    while (i < all.len) : (i += n) {
        if (n == 3 or all[i + 3] > 127) try colors.put(gpa, all[i..][0..3].*, {});
    }

    const count = colors.count() + @intFromBool(n == 4);
    var symbol_len: u5 = 1;
    while (@as(usize, 1) << (symbol_len * 6) < count) symbol_len += 1;

    try w.print("/* XPM */\nstatic char *image[] = {{\n\"{d} {d} {d} {d}\",\n", .{ image.width, image.height, count, symbol_len });
    const spaces: [max_symbol]u8 = @splat(' ');
    if (n == 4) try w.print("\"{s} c None\",\n", .{spaces[0..symbol_len]});
    for (colors.keys(), 0..) |c, index| {
        try w.print("\"{s} c #{x:0>2}{x:0>2}{x:0>2}\",\n", .{ symbol(index)[0..symbol_len], c[0], c[1], c[2] });
    }
    for (0..image.h()) |y| {
        try w.writeByte('"');
        for (0..image.w()) |x| {
            const pixel = image.pixel(x, y);
            const index = if (n == 3 or pixel[3] > 127) colors.getIndex(pixel[0..3].*) else null;
            try w.writeAll(if (index) |known| symbol(known)[0..symbol_len] else spaces[0..symbol_len]);
        }
        try w.writeAll(if (y + 1 < image.h()) "\",\n" else "\"};\n");
    }
}

/// Enough for all colors there are, and one more.
const max_symbol = 5;

fn symbol(index: usize) [max_symbol]u8 {
    var chars: [max_symbol]u8 = undefined;
    for (&chars, 0..) |*c, i| {
        const digit: u8 = @intCast(index >> @intCast(i * 6) & 63);
        c.* = switch (digit) {
            0...11 => '0' + digit,
            12...37 => 'A' + digit - 12,
            else => 'a' + digit - 38,
        };
    }
    return chars;
}

const testing = std.testing;

test "colors and comments" {
    const image = try load(
        \\/* XPM */
        \\static char * x[] = {
        \\/* "not this" */
        \\"3 2 4 1 0 0",
        \\"  c None",
        \\". m white c #FF0000",
        \\"/  s c c #123456789abc",
        \\"* g #0f0 s x",
        \\/* pixels */
        \\" ./",
        \\"*?"};
    );
    defer image.release();
    try testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0, 255, 0, 0, 255, 0x12, 0x56, 0x9a, 255 }, image.row(0));
    try testing.expectEqualSlices(u8, &.{ 0, 255, 0, 255, 0, 0, 0, 0, 0, 0, 0, 0 }, image.row(1));
}

test "data in the program, with two characters for a pixel" {
    const data = [_]?[*:0]const u8{ "2 1 2 2", "ab c #010203", "aa c #040506", "aaab" };
    var context: u8 = 0;
    const image = RGetImageFromXPMData(&context, &data).?;
    defer image.release();
    try testing.expectEqualSlices(u8, &.{ 4, 5, 6, 1, 2, 3 }, image.bytes());
}

test "broken files" {
    for ([_][]const u8{
        "",
        "/* XPM */",
        "/* XPM",
        "\"1 1 1 1",
        "\"0 1 1 1\"",
        "\"-1 1 1 1\"",
        "\"1 1 1\"",
        "\"1 1 1 1\"",
        "\"1 1 1 1\" \"\"",
        "\"1 1 1 1\" \"a\"",
        "\"1 1 1 1\" \"a c #12\"",
        "\"1 1 1 1\" \"a c #12345g\" \"a\"",
        "\"1 1 1 1\" \"a c #123456\"",
        "\"1 1 1 9\" \"aaaaaaaaa c #123456\" \"aaaaaaaaa\"",
    }) |text| try testing.expectError(error.BadImage, load(text));
}

test "what is saved can be loaded" {
    // The largest one has too many colors for two characters
    for ([_]image_zig.Format{ .rgb, .rgba }) |format| for ([_]usize{ 1, 7, 64, 90 }) |len| {
        const image = try Image.create(len, len, format);
        defer image.release();
        for (0..len) |y| for (0..len) |x| {
            const pixel = image.pixel(x, y);
            pixel[0..3].* = .{ @truncate(x), @truncate(y), 7 };
            if (format == .rgba) pixel[3] = 255;
        };
        if (format == .rgba) image.pixel(0, 0)[0..4].* = @splat(0);
        var w: std.Io.Writer.Allocating = .init(testing.allocator);
        defer w.deinit();
        try save(image, &w.writer);
        const again = try load(w.written());
        defer again.release();
        try testing.expectEqualSlices(u8, image.bytes(), again.bytes());
    };
}
