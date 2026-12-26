//! The script that Window Maker runs when it starts. WPrefs keeps one command in it.

const std = @import("std");
const builtin = @import("builtin");

const io = std.Io.Threaded.global_single_threaded.io();
const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

/// Puts the command there, instead of those that begin in the same way. If something goes wrong,
/// the old script stays.
pub fn setCommand(path: []const u8, beginning: []const u8, command: []const u8) !void {
    const directory = std.Io.Dir.cwd();
    const old: ?[]u8 = directory.readFileAlloc(io, path, gpa, .unlimited) catch |failure| switch (failure) {
        error.FileNotFound => null,
        else => return failure,
    };
    defer if (old) |text| gpa.free(text);
    const new = try withCommand(old orelse "#!/bin/sh\n", beginning, command);
    defer gpa.free(new);

    // As far as the umask allows it
    var file = try directory.createFileAtomic(io, path, .{ .replace = true, .permissions = .fromMode(0o777) });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, new);
    file.file.sync(io) catch {}; // not every file system can do this
    try file.replace(io);
}

/// The place of the first old one, or else at the end.
fn withCommand(script: []const u8, beginning: []const u8, command: []const u8) error{OutOfMemory}![]u8 {
    var new: std.ArrayList(u8) = .empty;
    errdefer new.deinit(gpa);
    var is_there = false;
    var lines = std.mem.splitScalar(u8, script, '\n');
    while (lines.next()) |line| {
        // After the end of the last one
        if (line.len == 0 and lines.peek() == null) break;
        const is_old = std.mem.startsWith(u8, line, beginning);
        if (is_old and is_there) continue;
        if (is_old) is_there = true;
        try new.print(gpa, "{s}\n", .{if (is_old) command else line});
    }
    if (!is_there) try new.print(gpa, "{s}\n", .{command});
    return new.toOwnedSlice(gpa);
}

const testing = std.testing;

fn expectScript(expected: []const u8, old: []const u8) !void {
    const new = try withCommand(old, "xset m", "xset m 20/10 4");
    defer gpa.free(new);
    try testing.expectEqualStrings(expected, new);
}

test withCommand {
    try expectScript("xset m 20/10 4\n", "");
    try expectScript("a\n\nb\nxset m 20/10 4\n", "a\n\nb");
    try expectScript("a\nxset m 20/10 4\n\n  xset m\n", "a\nxset m 1/1 1\n\nxset m\n  xset m\n");
    try expectScript("\nxset m 20/10 4\n", "\n");
    const long = @as([300]u8, @splat('x'));
    try expectScript(long ++ " xset m\nxset m 20/10 4\n", long ++ " xset m\n");
}

test setCommand {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(directory);
    const path = try std.fmt.allocPrint(gpa, "{s}/autostart", .{directory});
    defer gpa.free(path);
    for (0..2) |_| {
        try setCommand(path, "xset m", "xset m 1/10 4");
        const text = try tmp.dir.readFileAlloc(io, "autostart", gpa, .unlimited);
        defer gpa.free(text);
        try testing.expectEqualStrings("#!/bin/sh\nxset m 1/10 4\n", text);
    }
    const mode = (try tmp.dir.statFile(io, "autostart", .{})).permissions.toMode();
    try testing.expect(mode & 0o100 != 0);
}
