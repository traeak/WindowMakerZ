//! How a program was started. Each system tells it in its own way. Only the way of Linux could be
//! tried.

const std = @import("std");
const testing = std.testing;
const gpa = std.heap.c_allocator;
const system = @import("builtin").os.tag;

pub const Command = struct {
    /// The words point into it.
    text: []u8,
    words: [:null]?[*:0]u8,

    /// Takes the text, in which each word ends with a null byte. What comes after the last one
    /// is no word.
    fn split(text: []u8) error{ OutOfMemory, NoWords }!Command {
        errdefer gpa.free(text);
        const count = std.mem.countScalar(u8, text, 0);
        if (count == 0) return error.NoWords;
        const words = try gpa.allocSentinel(?[*:0]u8, count, null);
        var start: usize = 0;
        for (words) |*word| {
            const end = std.mem.findScalarPos(u8, text, start, 0).?;
            word.* = text[start..end :0].ptr;
            start = end + 1;
        }
        return .{ .text = text, .words = words };
    }

    pub fn free(command: Command) void {
        gpa.free(command.words);
        gpa.free(command.text);
    }
};

/// Nothing if the system does not tell it.
pub fn commandOf(process: c_int) ?Command {
    const text = (switch (system) {
        .linux => readFile(process),
        .freebsd => ask(&.{ kern, 14, 7, process }),
        .dragonfly => ask(&.{ kern, 14, 9, process }),
        .netbsd => ask(&.{ kern, 48, process, 1 }),
        .openbsd => askOpenBsd(process),
        .macos => askMac(process),
        else => return null,
    } catch return null) orelse return null;
    return Command.split(text) catch null;
}

// Linux

fn readFile(process: c_int) !?[]u8 {
    var buffer: [32]u8 = undefined;
    const path = try std.fmt.bufPrintSentinel(&buffer, "/proc/{d}/cmdline", .{process}, 0);
    const file = std.c.open(path, .{});
    if (file < 0) return null;
    defer _ = std.c.close(file);

    var text: std.ArrayList(u8) = .empty;
    errdefer text.deinit(gpa);
    while (true) {
        try text.ensureUnusedCapacity(gpa, 4096);
        const free = text.unusedCapacitySlice();
        const count = std.c.read(file, free.ptr, free.len);
        switch (std.c.errno(count)) {
            .SUCCESS => {},
            .INTR => continue,
            else => return error.Unreadable,
        }
        if (count == 0) return try text.toOwnedSlice(gpa);
        text.items.len += @intCast(count);
    }
}

// The others have sysctl()

const kern = 1;

/// What the system has under this name.
fn askFor(name: []const c_int) !?[]u8 {
    var most: c_int = 0;
    var size: usize = @sizeOf(c_int);
    if (std.c.sysctl(&[_]c_int{ kern, 8 }, 2, &most, &size, null, 0) < 0 or most <= 0) return null;

    const buffer = try gpa.alignedAlloc(u8, .of(usize), @intCast(most));
    defer gpa.free(buffer);
    size = buffer.len;
    if (std.c.sysctl(name.ptr, @intCast(name.len), buffer.ptr, &size, null, 0) < 0) return null;
    return try gpa.dupe(u8, buffer[0..size]);
}

fn ask(name: []const c_int) !?[]u8 {
    const text = try askFor(name) orelse return null;
    if (text.len > 0 and text[0] != 0) return text;
    gpa.free(text);
    return null;
}

/// It has a list of pointers first, which are only right where the system has put it.
fn askOpenBsd(process: c_int) !?[]u8 {
    const name = [_]c_int{ kern, 55, process, 1 };
    const buffer = try gpa.alignedAlloc(u8, .of(usize), 512 * 1024);
    defer gpa.free(buffer);
    var size = buffer.len;
    if (std.c.sysctl(&name, name.len, buffer.ptr, &size, null, 0) < 0) return null;

    var text: std.ArrayList(u8) = .empty;
    errdefer text.deinit(gpa);
    const words: [*:null]const ?[*:0]const u8 = @ptrCast(buffer.ptr);
    for (std.mem.span(words)) |word| {
        try text.appendSlice(gpa, std.mem.span(word.?));
        try text.append(gpa, 0);
    }
    return try text.toOwnedSlice(gpa);
}

fn askMac(process: c_int) !?[]u8 {
    const all = try askFor(&.{ kern, 49, process }) orelse return null;
    defer gpa.free(all);
    return try gpa.dupe(u8, wordsOfMac(all) orelse return null);
}

/// The number of words, the path of the program, some null bytes, the words, and the environment.
fn wordsOfMac(all: []const u8) ?[]const u8 {
    if (all.len < @sizeOf(c_int)) return null;
    const count = std.mem.readInt(c_int, all[0..@sizeOf(c_int)], @import("builtin").cpu.arch.endian());
    const path_end = std.mem.findScalarPos(u8, all, @sizeOf(c_int), 0) orelse return null;
    const start = std.mem.findNonePos(u8, all, path_end, "\x00") orelse return null;
    var end = start;
    var i: c_int = 0;
    while (i < count) : (i += 1) end = (std.mem.findScalarPos(u8, all, end, 0) orelse return null) + 1;
    return all[start..end];
}

fn expectWords(expected: []const []const u8, text: []const u8) !void {
    const command: Command = try .split(try gpa.dupe(u8, text));
    defer command.free();
    try testing.expectEqual(expected.len, command.words.len);
    for (expected, command.words) |word, found| try testing.expectEqualStrings(word, std.mem.span(found.?));
    try testing.expectEqual(null, command.words.ptr[command.words.len]);
}

test "words" {
    try expectWords(&.{"ls"}, "ls\x00");
    try expectWords(&.{ "ls", "", "-l", "" }, "ls\x00\x00-l\x00\x00");
    try expectWords(&.{""}, "\x00");
    try expectWords(&.{"cut"}, "cut\x00off");
    try testing.expectError(error.NoWords, Command.split(try gpa.dupe(u8, "")));
    try testing.expectError(error.NoWords, Command.split(try gpa.dupe(u8, "title")));
}

test "words on macOS" {
    const two: [4]u8 = @bitCast(@as(c_int, 2));
    try testing.expectEqualStrings("ls\x00-l\x00", wordsOfMac(two ++ "/bin/ls\x00\x00\x00ls\x00-l\x00HOME=/\x00").?);
    try testing.expectEqualStrings("ls\x00\x00", wordsOfMac(two ++ "/bin/ls\x00ls\x00\x00HOME=/\x00").?);
    try testing.expectEqual(null, wordsOfMac(two ++ "/bin/ls\x00ls\x00"));
    try testing.expectEqual(null, wordsOfMac(two ++ "/bin/ls"));
    try testing.expectEqual(null, wordsOfMac("a"));
}

test "a process" {
    if (system != .linux) return;
    const command = commandOf(std.c.getpid()).?;
    defer command.free();
    try testing.expect(std.mem.span(command.words[0].?).len > 0);
    try testing.expectEqual(null, commandOf(-1));
}
