//! Finds the files of images that the configuration asks for.

const std = @import("std");
const common = @import("common.zig");
const files = @import("base").files;
const gpa = common.gpa;

/// Returns the path for wfree(), or NULL.
export fn FindImage(c_directories: ?[*:0]const u8, file: [*:0]const u8) ?[*:0]u8 {
    const directories = if (c_directories) |list| std.mem.span(list) else "";
    const name = std.mem.span(file);
    // Something else may come after a colon
    if (std.mem.findScalarLast(u8, name, ':')) |colon| {
        if (find(directories, name[0..colon], "")) |path| return path;
    }
    if (files.find(directories, name)) |path| return path;
    // The icons of Window Maker were TIFF files, and old configurations ask for them
    if (!std.mem.endsWith(u8, name, ".tiff")) return null;
    return find(directories, name[0 .. name.len - ".tiff".len], ".png");
}

fn find(directories: []const u8, name: []const u8, extension: []const u8) ?[*:0]u8 {
    const file = std.fmt.allocPrintSentinel(gpa, "{s}{s}", .{ name, extension }, 0) catch common.oom();
    defer gpa.free(file);
    return (files.find(directories, file) orelse return null).ptr;
}
