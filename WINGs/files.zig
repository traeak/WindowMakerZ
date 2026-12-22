//! Finds and copies files.

const std = @import("std");
const common = @import("common.zig");
const paths = @import("paths.zig");
const PropList = @import("proplist.zig").PropList;
const dupe = @import("strings.zig").dupe;
const gpa = common.gpa;
const io = common.io;
const oom = common.oom;
const tr = common.tr;
const span = std.mem.span;
const Dir = std.Io.Dir;

/// Do not free it.
pub export fn wgethomedir() [*:0]const u8 {
    const static = struct {
        var home: ?[*:0]const u8 = null;
    };
    if (static.home == null) static.home = findHome();
    return static.home.?;
}

fn findHome() [*:0]const u8 {
    if (std.c.getenv("HOME")) |home| return dupe(span(home));
    const user = std.c.getpwuid(std.c.getuid()) orelse {
        common.err(@src(), tr("could not get password entry for UID %i"), .{std.c.getuid()});
        return "/";
    };
    return if (user.dir) |home| dupe(span(home)) else "/";
}

/// The next call of getpw*() may overwrite the result.
fn homeOf(name: []const u8) ?[]const u8 {
    const c_name = dupe(name);
    defer gpa.free(c_name);
    const user = std.c.getpwnam(c_name) orelse {
        common.err(@src(), tr("could not get password entry for user %s"), .{c_name.ptr});
        return null;
    };
    return if (user.dir) |home| span(home) else "/";
}

/// Some variables have a default value.
fn getVariable(name: []const u8) ?[]const u8 {
    if (paths.xdgDirectory(name)) |path| return path;
    const c_name = dupe(name);
    defer gpa.free(c_name);
    return if (std.c.getenv(c_name)) |value| span(value) else null;
}

/// Expands ~, ~user, $(NAME) and $NAME; the latter ends at the next slash.
/// Variables that are not set stay as they are.
pub export fn wexpandpath(c_path: [*:0]const u8) ?[*:0]u8 {
    var rest: []const u8 = span(c_path);
    var out: std.ArrayList(u8) = .empty;
    if (rest.len > 0 and rest[0] == '~') {
        const end = std.mem.findScalar(u8, rest, '/') orelse rest.len;
        const home = if (end == 1) span(wgethomedir()) else homeOf(rest[1..end]) orelse {
            common.err(@src(), tr("could not expand %s"), .{c_path});
            return null;
        };
        out.appendSlice(gpa, home) catch oom();
        rest = rest[end..];
    }
    while (std.mem.findScalar(u8, rest, '$')) |start| {
        out.appendSlice(gpa, rest[0..start]) catch oom();
        rest = rest[start..];
        const name, const end = if (std.mem.startsWith(u8, rest, "$(")) parens: {
            const close = std.mem.findScalar(u8, rest, ')') orelse break;
            break :parens .{ rest[2..close], close + 1 };
        } else plain: {
            const slash = std.mem.findScalar(u8, rest, '/') orelse rest.len;
            break :plain .{ rest[1..slash], slash };
        };
        out.appendSlice(gpa, getVariable(name) orelse rest[0..end]) catch oom();
        rest = rest[end..];
    }
    out.appendSlice(gpa, rest) catch oom();
    return out.toOwnedSliceSentinel(gpa, 0) catch oom();
}

fn exists(path: [*:0]const u8) bool {
    return std.c.access(path, std.c.F_OK) == 0;
}

/// Expands the path. Null if there is no such file.
fn expandExisting(path: [*:0]const u8) ?[*:0]u8 {
    const expanded = wexpandpath(path) orelse return null;
    if (exists(expanded)) return expanded;
    gpa.free(span(expanded));
    return null;
}

fn findIn(dir: []const u8, file: [*:0]const u8) ?[*:0]u8 {
    const path = std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ dir, file }, 0) catch oom();
    defer gpa.free(path);
    return expandExisting(path);
}

fn findAsIs(file: [*:0]const u8) ?[*:0]u8 {
    return if (exists(file)) dupe(span(file)) else expandExisting(file);
}

/// Looks for the file in directories that are separated by colons. Null if it
/// is nowhere.
pub export fn wfindfile(dirs: ?[*:0]const u8, file_or_null: ?[*:0]const u8) ?[*:0]u8 {
    const file = file_or_null orelse return null;
    const list = if (dirs) |list| span(list) else "";
    if (list.len == 0) return findAsIs(file);
    switch (file[0]) {
        '/', '~', '$' => return findAsIs(file),
        else => {},
    }
    var it = std.mem.tokenizeScalar(u8, list, ':');
    while (it.next()) |dir| {
        if (findIn(dir, file)) |path| return path;
    }
    return null;
}

/// The same with an array of strings.
export fn wfindfileinarray(array: ?*const PropList, file_or_null: ?[*:0]const u8) ?[*:0]u8 {
    const file = file_or_null orelse return null;
    if (array == null or file[0] == '/' or file[0] == '~') return findAsIs(file);
    const dirs = switch (array.?.value) {
        .array => |list| list.items,
        else => return null,
    };
    for (dirs) |dir| switch (dir.value) {
        .string => |name| if (findIn(name, file)) |path| return path,
        else => {},
    };
    return null;
}

/// Copies a regular file and its permissions. The name of the directory ends
/// with a slash. Returns 0, or -1 if it fails.
export fn wcopy_file(dir: [*:0]const u8, source: [*:0]const u8, name: [*:0]const u8) c_int {
    const target = std.mem.concatWithSentinel(gpa, u8, &.{ span(dir), span(name) }, 0) catch oom();
    defer gpa.free(target);
    const stat = Dir.cwd().statFile(io, span(source), .{ .follow_symlinks = false }) catch |e| {
        common.err(@src(), tr("Could not open input file \"%s\": %s"), .{ source, @errorName(e).ptr });
        return -1;
    };
    if (stat.kind != .file) return -1;
    Dir.cwd().copyFile(span(source), .cwd(), target, io, .{}) catch |e| {
        common.err(@src(), tr("Could not create target file \"%s\": %s"), .{ target.ptr, @errorName(e).ptr });
        return -1;
    };
    return 0;
}

const testing = std.testing;

fn expectExpanded(path: [*:0]const u8, expected: []const u8) !void {
    const expanded = span(wexpandpath(path).?);
    defer gpa.free(expanded);
    try testing.expectEqualStrings(expected, expanded);
}

test "expand paths" {
    try expectExpanded("", "");
    try expectExpanded("/a/~/b", "/a/~/b");
    try expectExpanded("/a/$WM_UNSET_1/$(WM_UNSET_2)b", "/a/$WM_UNSET_1/$(WM_UNSET_2)b");
    try expectExpanded("$(never closed", "$(never closed");
    try expectExpanded("~root/x", "/root/x");
    const path = span(std.c.getenv("PATH") orelse return);
    const both = try std.mem.concat(testing.allocator, u8, &.{ path, "/", path, ".d/$" });
    defer testing.allocator.free(both);
    try expectExpanded("$PATH/$(PATH).d/$", both);
}

test "find files" {
    try testing.expectEqual(null, wfindfile("/dev", null));
    try testing.expectEqual(null, wfindfile("/dev:/etc", "no such file"));
    const found = span(wfindfile("/nowhere::/dev", "null").?);
    defer gpa.free(found);
    try testing.expectEqualStrings("/dev/null", found);
}
