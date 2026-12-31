//! Archives of pictures. They are unpacked into temporary folders, which are removed at the end.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;
const gpa = common.gpa;
const watcher_zig = @import("watcher.zig");
const Watcher = watcher_zig.Watcher;
const Dir = std.Io.Dir;

const io = std.Io.Threaded.global_single_threaded.io();

const extensions = [_][]const u8{ ".cbz", ".zip", ".cbr", ".rar", ".cbt", ".cb7", ".tar", ".7z", ".tar.gz", ".tar.bz2" };

pub fn isArchive(path: []const u8) bool {
    for (extensions) |extension| if (std.ascii.endsWithIgnoreCase(path, extension)) return true;
    return false;
}

var folders: std.ArrayList([:0]const u8) = .empty;
/// Removes them if we cannot do it ourselves.
var watcher: ?Watcher = null;

/// For atexit(). The watcher has nothing left to do then.
pub fn removeFolders() callconv(.c) void {
    for (folders.items) |folder| Dir.cwd().deleteTree(io, folder) catch {};
    folders.clearRetainingCapacity();
}

fn newFolder() ?[:0]const u8 {
    // The watcher has to know the folder before we can end
    const held: watcher_zig.HeldSignals = .start();
    defer held.release();
    const folder = gpa.dupeSentinel(u8, "/tmp/wmiv_XXXXXX", 0) catch common.oom();
    if (c.mkdtemp(folder.ptr) == null) {
        c.perror("mkdtemp");
        gpa.free(folder);
        return null;
    }
    folders.append(gpa, folder) catch common.oom();
    if (watcher == null) watcher = .start();
    if (watcher) |known| known.add(folder);
    return folder;
}

/// The folder with the pictures. The caller frees the name.
pub fn unpack(path: [*:0]const u8) ?[]const u8 {
    const folder = newFolder() orelse return null;
    if (!unpackInto(path, folder)) return null;
    return findFiles(folder) orelse gpa.dupe(u8, folder) catch common.oom();
}

fn unpackInto(path: [*:0]const u8, folder: []const u8) bool {
    const archive = c.archive_read_new() orelse common.oom();
    defer _ = c.archive_read_free(archive);
    _ = c.archive_read_support_filter_all(archive);
    _ = c.archive_read_support_format_all(archive);
    if (c.archive_read_open_filename(archive, path, 10240) != c.ARCHIVE_OK) {
        _ = c.fprintf(c.stderr, "Error: failed to open archive: %s\n", path);
        return false;
    }

    var entry: ?*c.struct_archive_entry = undefined;
    const last = while (true) {
        const result = c.archive_read_next_header(archive, &entry);
        if (result != c.ARCHIVE_OK) break result;
        const name = std.mem.span(@as(?[*:0]const u8, c.archive_entry_pathname(entry)) orelse continue);
        const is_file = c.archive_entry_filetype(entry) == c.S_IFREG;
        if (!is_file or c.archive_entry_size(entry) <= 0) continue;
        // It could be anywhere
        if (leavesFolder(name)) {
            _ = c.fprintf(c.stderr, "Warning: ignoring %s in the archive\n", name.ptr);
            continue;
        }
        unpackFile(archive, folder, name) catch {};
    };
    if (last != c.ARCHIVE_EOF) _ = c.fputs("Warning: archive reading ended with error\n", c.stderr);
    return true;
}

fn unpackFile(archive: *c.struct_archive, folder: []const u8, name: []const u8) !void {
    const path = std.fmt.allocPrint(gpa, "{s}/{s}", .{ folder, name }) catch common.oom();
    defer gpa.free(path);
    try Dir.cwd().createDirPath(io, std.fs.path.dirname(path).?);
    const file = try Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buffer: [8192]u8 = undefined;
    while (true) {
        const count = c.archive_read_data(archive, &buffer, buffer.len);
        if (count <= 0) return;
        try file.writeStreamingAll(io, buffer[0..@intCast(count)]);
    }
}

fn leavesFolder(path: []const u8) bool {
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return true;
    return false;
}

/// This folder, or the first one in it that has files. The caller frees the name.
fn findFiles(path: []const u8) ?[]const u8 {
    var folder = Dir.cwd().openDir(io, path, .{ .iterate = true }) catch return null;
    defer folder.close(io);

    var inner: std.ArrayList([]const u8) = .empty;
    defer {
        for (inner.items) |name| gpa.free(name);
        inner.deinit(gpa);
    }
    var entries = folder.iterate();
    while (entries.next(io) catch null) |entry| {
        const stat = folder.statFile(io, entry.name, .{}) catch continue;
        switch (stat.kind) {
            .file => return gpa.dupe(u8, path) catch common.oom(),
            .directory => inner.append(gpa, std.fmt.allocPrint(gpa, "{s}/{s}", .{ path, entry.name }) catch common.oom()) catch common.oom(),
            else => {},
        }
    }
    for (inner.items) |name| if (findFiles(name)) |found| return found;
    return null;
}

test isArchive {
    for ([_][]const u8{ "a.zip", "/x/b.CBZ", "a.tar.gz", "a.Tar.BZ2", ".7z" }) |path| try std.testing.expect(isArchive(path));
    for ([_][]const u8{ "a.png", "zip", "a.gz", "a.zip/", "" }) |path| try std.testing.expect(!isArchive(path));
}

test leavesFolder {
    for ([_][]const u8{ "..", "../a", "a/../../b", "a/..", "/../a" }) |path| try std.testing.expect(leavesFolder(path));
    for ([_][]const u8{ "a", "a/b..", "..a/b", "a/.../b", "/a", "." }) |path| try std.testing.expect(!leavesFolder(path));
}
