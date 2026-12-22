//! Directories below $WMAKER_USER_ROOT.

const std = @import("std");
const common = @import("common.zig");
const io = common.io;
const tr = common.tr;
const Dir = std.Io.Dir;

extern fn wusergnusteppath() ?[*:0]const u8;
extern fn wuserdatapath() [*:0]const u8;
extern fn wdefaultspathfordomain(domain: [*:0]const u8) [*:0]u8;
extern fn wfree(ptr: ?*anyopaque) void;

fn isBelow(path: []const u8, dir: []const u8) bool {
    const rest = std.mem.cutPrefix(u8, path, dir) orelse return false;
    return std.mem.endsWith(u8, dir, "/") or std.mem.startsWith(u8, rest, "/");
}

/// Creates the directory of a file. A path that ends in a slash is a directory
/// itself. Refuses to create anything outside of $WMAKER_USER_ROOT.
///
/// Returns 1 on success, 0 on failure
export fn wmkdirhier(c_path: [*:0]const u8) c_int {
    const path = std.mem.span(c_path);
    const root = std.mem.span(wusergnusteppath() orelse return 0);
    if (!isBelow(path, root)) return 0;

    const dir = path[0..std.mem.findScalarLast(u8, path, '/').?];
    Dir.cwd().createDirPath(io, dir) catch {
        common.err(@src(), tr("Could not create component %s"), .{c_path});
        return 0;
    };
    return 1;
}

/// Removes a directory with everything in it. Refuses to remove anything
/// outside of the directories Defaults and Library in $WMAKER_USER_ROOT.
///
/// Returns 1 on success, 0 on failure
export fn wrmdirhier(c_path: [*:0]const u8) c_int {
    const path = std.mem.span(c_path);
    const defaults = wdefaultspathfordomain("");
    defer wfree(defaults);
    if (!isBelow(path, std.mem.span(wuserdatapath())) and !isBelow(path, std.mem.span(defaults))) return 0;

    Dir.cwd().deleteTree(io, path) catch return 0;
    return 1;
}

test isBelow {
    try std.testing.expect(isBelow("/home/me/GNUstep/Defaults/x", "/home/me/GNUstep"));
    try std.testing.expect(isBelow("/home/me/GNUstep/x", "/home/me/GNUstep/"));
    try std.testing.expect(!isBelow("/home/me/GNUstep2/x", "/home/me/GNUstep"));
    try std.testing.expect(!isBelow("/home/me/GNUstep", "/home/me/GNUstep"));
}
