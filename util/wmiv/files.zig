//! The files that can be shown, and which one is.

const std = @import("std");
const Dir = std.Io.Dir;

const io = std.Io.Threaded.global_single_threaded.io();

pub const Way = enum { next, previous };

pub const Files = struct {
    gpa: std.mem.Allocator,
    paths: std.ArrayList([:0]const u8) = .empty,
    position: usize = 0,

    pub fn deinit(files: *Files) void {
        for (files.paths.items) |path| files.gpa.free(path);
        files.paths.deinit(files.gpa);
    }

    pub fn count(files: Files) usize {
        return files.paths.items.len;
    }

    pub fn current(files: Files) ?[:0]const u8 {
        return if (files.count() > 0) files.paths.items[files.position] else null;
    }

    /// Adds a file, or those in a folder sorted by name. Nothing if it does not exist.
    pub fn add(files: *Files, path: []const u8) error{OutOfMemory}!void {
        var folder = Dir.cwd().openDir(io, path, .{ .iterate = true }) catch {
            _ = Dir.cwd().statFile(io, path, .{ .follow_symlinks = false }) catch return;
            return files.append(try files.gpa.dupeSentinel(u8, path, 0));
        };
        defer folder.close(io);

        const first = files.count();
        const separator = if (std.mem.endsWith(u8, path, "/")) "" else "/";
        var entries = folder.iterate();
        while (entries.next(io) catch null) |entry| {
            const stat = folder.statFile(io, entry.name, .{ .follow_symlinks = false }) catch continue;
            if (stat.kind == .directory) continue;
            try files.append(try std.fmt.allocPrintSentinel(files.gpa, "{s}{s}{s}", .{ path, separator, entry.name }, 0));
        }
        std.mem.sort([:0]const u8, files.paths.items[first..], {}, isBefore);
    }

    fn append(files: *Files, path: [:0]const u8) error{OutOfMemory}!void {
        errdefer files.gpa.free(path);
        try files.paths.append(files.gpa, path);
    }

    fn isBefore(_: void, a: [:0]const u8, b: [:0]const u8) bool {
        return std.mem.lessThan(u8, a, b);
    }

    /// After the last one comes the first.
    pub fn move(files: *Files, way: Way) void {
        files.position = switch (way) {
            .next => if (files.position + 1 < files.count()) files.position + 1 else 0,
            .previous => (if (files.position > 0) files.position else files.count()) - 1,
        };
    }

    /// Goes on with the one that would have been reached from it.
    pub fn removeCurrent(files: *Files, way: Way) void {
        files.gpa.free(files.paths.orderedRemove(files.position));
        if (files.count() == 0) return;
        switch (way) {
            .next => if (files.position == files.count()) {
                files.position = 0;
            },
            .previous => files.move(.previous),
        }
    }
};

fn testFiles(names: []const []const u8) !Files {
    var files: Files = .{ .gpa = std.testing.allocator };
    errdefer files.deinit();
    for (names) |name| try files.append(try files.gpa.dupeSentinel(u8, name, 0));
    return files;
}

test "around the ends" {
    var files = try testFiles(&.{ "a", "b", "c" });
    defer files.deinit();
    for ("bcab") |name| {
        files.move(.next);
        try std.testing.expectEqualStrings(&.{name}, files.current().?);
    }
    for ("acba") |name| {
        files.move(.previous);
        try std.testing.expectEqualStrings(&.{name}, files.current().?);
    }
}

test "removing files" {
    const cases = [_]struct { usize, Way, []const u8 }{
        .{ 0, .next, "b" },     .{ 1, .next, "c" },     .{ 2, .next, "a" },
        .{ 0, .previous, "c" }, .{ 1, .previous, "a" }, .{ 2, .previous, "b" },
    };
    for (cases) |case| {
        const position, const way, const expected = case;
        var files = try testFiles(&.{ "a", "b", "c" });
        defer files.deinit();
        files.position = position;
        files.removeCurrent(way);
        try std.testing.expectEqualStrings(expected, files.current().?);
    }
    for (std.enums.values(Way)) |way| {
        var files = try testFiles(&.{"a"});
        defer files.deinit();
        files.removeCurrent(way);
        try std.testing.expectEqual(null, files.current());
    }
}

test "a folder" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{ "b", "a", "C" }) |name| (try tmp.dir.createFile(io, name, .{})).close(io);
    try tmp.dir.createDirPath(io, "folder");
    const path = try tmp.dir.realPathFileAlloc(io, ".", std.testing.allocator);
    defer std.testing.allocator.free(path);

    var files: Files = .{ .gpa = std.testing.allocator };
    defer files.deinit();
    try files.add(path);
    try std.testing.expectEqual(3, files.count());
    for (files.paths.items, "Cab") |found, name| try std.testing.expectEqualStrings(&.{name}, std.fs.path.basename(found));
    try files.add(files.paths.items[0]);
    try files.add("/nowhere/at/all");
    try std.testing.expectEqual(4, files.count());
}
