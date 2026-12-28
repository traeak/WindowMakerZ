//! The images that come with WPrefs.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;

var directory: [:0]const u8 = c.RESOURCE_PATH;
/// The one of the program, if it was started with a path.
var beside: ?[]const u8 = null;

/// They may also be beside the program or in the directory above it.
pub fn init(program: [:0]const u8) void {
    if (std.mem.findScalarLast(u8, program, '/')) |slash| beside = program[0..slash];
    for ([_][:0]const u8{ c.RESOURCE_PATH, ".", ".." }) |path| {
        directory = path;
        gpa.free(find("WPrefs.png") orelse continue);
        return;
    }
}

/// The caller has to free the path.
pub fn find(name: []const u8) ?[:0]u8 {
    return findIn(directory, name) orelse findIn(beside orelse return null, name);
}

fn findIn(parent: []const u8, name: []const u8) ?[:0]u8 {
    const path = std.mem.concatWithSentinel(gpa, u8, &.{ parent, "/", name }, 0) catch common.oom();
    if (c.access(path, c.F_OK) == 0) return path;
    gpa.free(path);
    return null;
}
