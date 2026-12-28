//! Finds and copies files.

const std = @import("std");
const files = @import("base").files;
const PropList = @import("base").proplist.PropList;
const span = std.mem.span;

/// Do not free it.
export fn wgethomedir() [*:0]const u8 {
    return files.homeDirectory();
}

/// Expands ~, ~user, $(NAME) and $NAME; the latter ends at the next slash.
/// Variables that are not set stay as they are.
export fn wexpandpath(path: [*:0]const u8) ?[*:0]u8 {
    return (files.expand(span(path)) orelse return null).ptr;
}

/// Looks for the file in directories that are separated by colons. Null if it
/// is nowhere.
export fn wfindfile(dirs: ?[*:0]const u8, file: ?[*:0]const u8) ?[*:0]u8 {
    const list = if (dirs) |list| span(list) else "";
    return (files.find(list, span(file orelse return null)) orelse return null).ptr;
}

/// The same with an array of strings.
export fn wfindfileinarray(array: ?*const PropList, file: ?[*:0]const u8) ?[*:0]u8 {
    return (files.findInArray(array, span(file orelse return null)) orelse return null).ptr;
}

/// Copies a regular file and its permissions. The name of the directory ends
/// with a slash. Returns 0, or -1 if it fails.
export fn wcopy_file(dir: [*:0]const u8, source: [*:0]const u8, name: [*:0]const u8) c_int {
    return if (files.copy(span(dir), span(source), span(name))) 0 else -1;
}
