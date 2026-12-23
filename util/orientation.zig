//! How a camera was held: the orientation in the Exif data of a JPEG file.

const std = @import("std");
const Reader = std.Io.Reader;

const io = std.Io.Threaded.global_single_threaded.io();

/// 1 to 8 as Exif defines them, or 0 if the file does not tell.
export fn wmivOrientation(path: [*:0]const u8) c_int {
    const file = std.Io.Dir.cwd().openFile(io, std.mem.span(path), .{}) catch return 0;
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var reader = file.reader(io, &buffer);
    return inJpeg(&reader.interface) catch null orelse 0;
}

/// The data is in one of the segments before the image.
fn inJpeg(r: *Reader) Reader.Error!?u8 {
    if (try r.takeInt(u16, .big) != 0xffd8) return null;
    while (true) {
        if (try r.takeByte() != 0xff) return null;
        var marker: u8 = 0xff;
        while (marker == 0xff) marker = try r.takeByte();
        switch (marker) {
            // These have no length
            0x01, 0xd0...0xd7 => continue,
            // The image or the end
            0xda, 0xd9 => return null,
            else => {},
        }
        const len = std.math.sub(u16, try r.takeInt(u16, .big), 2) catch return null;
        if (marker != 0xe1) {
            try r.discardAll(len);
            continue;
        }
        var segment: [std.math.maxInt(u16)]u8 = undefined;
        try r.readSliceAll(segment[0..len]);
        // Others use this segment as well
        const start = "Exif\x00\x00";
        if (std.mem.startsWith(u8, segment[0..len], start)) return inTiff(segment[start.len..len]);
    }
}

/// Exif has the form of a TIFF file. The first directory describes the image.
fn inTiff(data: []const u8) ?u8 {
    if (data.len < 8) return null;
    const endian: std.builtin.Endian = if (std.mem.startsWith(u8, data, "II"))
        .little
    else if (std.mem.startsWith(u8, data, "MM"))
        .big
    else
        return null;
    if (std.mem.readInt(u16, data[2..4], endian) != 42) return null;

    const offset = std.mem.readInt(u32, data[4..8], endian);
    if (offset > data.len) return null;
    const directory = data[offset..];
    if (directory.len < 2) return null;
    const count = std.mem.readInt(u16, directory[0..2], endian);
    var rest = directory[2..];
    for (0..count) |_| {
        if (rest.len < 12) return null;
        const entry = rest[0..12];
        rest = rest[12..];
        if (std.mem.readInt(u16, entry[0..2], endian) != 0x0112) continue;
        const short = 3;
        if (std.mem.readInt(u16, entry[2..4], endian) != short) return null;
        if (std.mem.readInt(u32, entry[4..8], endian) != 1) return null;
        const value = std.mem.readInt(u16, entry[8..10], endian);
        return if (value >= 1 and value <= 8) @intCast(value) else null;
    }
    return null;
}

const testing = std.testing;

fn parse(bytes: []const u8) Reader.Error!?u8 {
    var r: Reader = .fixed(bytes);
    return inJpeg(&r);
}

const little = "II\x2a\x00\x08\x00\x00\x00" ++ "\x02\x00" ++
    "\x0f\x01\x02\x00\x01\x00\x00\x00A\x00\x00\x00" ++
    "\x12\x01\x03\x00\x01\x00\x00\x00\x06\x00\x00\x00";
const big = "MM\x00\x2a\x00\x00\x00\x08" ++ "\x00\x01" ++
    "\x01\x12\x00\x03\x00\x00\x00\x01\x00\x08\x00\x00";
const before = "\xff\xd8" ++ "\xff\xe0\x00\x04JF" ++ "\xff\xe1\x00\x06http" ++ "\xff\xff\xe1";

fn jpeg(comptime tiff: []const u8) *const [before.len + 10 + tiff.len]u8 {
    return before ++ .{ 0, tiff.len + 8 } ++ "Exif\x00\x00" ++ tiff ++ "\xff\xda";
}

test "both byte orders" {
    try testing.expectEqual(6, try parse(jpeg(little)));
    try testing.expectEqual(8, try parse(jpeg(big)));
}

test "files without it" {
    try testing.expectEqual(null, try parse("\x89PNG\r\n"));
    try testing.expectEqual(null, try parse("\xff\xd8\xff\xda"));
    try testing.expectEqual(null, try parse("\xff\xd8\xff\xe1\x00\x01"));
    try testing.expectEqual(null, try parse(jpeg("")));
    // Orientations that do not exist
    inline for (.{ 0, 9, 255 }) |value| {
        try testing.expectEqual(null, inTiff(big[0 .. big.len - 3] ++ .{value} ++ big[big.len - 2 ..]));
    }
}

test "broken files" {
    const whole = comptime jpeg(little);
    for (0..whole.len - 2) |len| try testing.expectError(error.EndOfStream, parse(whole[0..len]));
    for (0..little.len) |len| try testing.expectEqual(null, inTiff(little[0..len]));
    // The directory is behind the end
    try testing.expectEqual(null, inTiff("II\x2a\x00\xff\xff\xff\xff"));

    var prng: std.Random.DefaultPrng = .init(1);
    for (0..20_000) |_| {
        var bytes = whole[0..whole.len].*;
        for (0..3) |_| bytes[prng.random().uintLessThan(usize, bytes.len)] = prng.random().int(u8);
        const found = parse(&bytes) catch null orelse continue;
        try testing.expect(found >= 1 and found <= 8);
    }
}
