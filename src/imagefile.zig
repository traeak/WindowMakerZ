//! Finds the files of images that the configuration asks for.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;

/// Returns the path for wfree(), or NULL.
export fn FindImage(directories: ?[*:0]const u8, file: [*:0]const u8) ?[*:0]u8 {
    const name = std.mem.span(file);
    // Something else may come after a colon
    if (std.mem.findScalarLast(u8, name, ':')) |colon| {
        if (find(directories, name[0..colon], "")) |path| return path;
    }
    if (c.wfindfile(directories, file)) |path| return path;
    // The icons of Window Maker were TIFF files, and old configurations ask for them
    if (!std.mem.endsWith(u8, name, ".tiff")) return null;
    return find(directories, name[0 .. name.len - ".tiff".len], ".png");
}

fn find(directories: ?[*:0]const u8, name: []const u8, extension: []const u8) ?[*:0]u8 {
    const file = std.fmt.allocPrintSentinel(gpa, "{s}{s}", .{ name, extension }, 0) catch common.oom();
    defer gpa.free(file);
    return c.wfindfile(directories, file);
}
