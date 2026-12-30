//! The lists of windows that a screen has: those that are selected, and those that each
//! shortcut brings back. A list can be there without windows, which is not the same as none.

const std = @import("std");
const common = @import("common.zig");
const window_zig = @import("window.zig");
const c = common.c;
const gpa = common.gpa;
const Window = window_zig.Window;
const List = std.ArrayList(*Window);
pub const Handle = ?*List;

fn of(handle: Handle) ?*List {
    return @ptrCast(@alignCast(handle));
}

/// None if there is no list.
pub fn windows(handle: Handle) []const *Window {
    return if (of(handle)) |list| list.items else &.{};
}

pub fn has(handle: Handle, window: *const Window) bool {
    return std.mem.findScalar(*const Window, windows(handle), window) != null;
}

/// Makes the list if there is none.
pub fn add(handle: *Handle, window: *Window) void {
    append(handle, &.{window});
}

/// These instead of the old ones.
pub fn set(handle: *Handle, new: []const *Window) void {
    free(handle);
    append(handle, new);
}

fn append(handle: *Handle, new: []const *Window) void {
    const list = of(handle.*) orelse made: {
        const made = gpa.create(List) catch common.oom();
        made.* = .empty;
        handle.* = @ptrCast(made);
        break :made made;
    };
    list.appendSlice(gpa, new) catch common.oom();
}

/// The list stays, also without windows.
pub fn remove(handle: Handle, window: *const Window) void {
    const list = of(handle) orelse return;
    const i = std.mem.findScalar(*const Window, list.items, window) orelse return;
    _ = list.orderedRemove(i);
}

/// The first one becomes the last.
pub fn rotate(handle: Handle) void {
    const list = of(handle) orelse return;
    if (list.items.len > 0) std.mem.rotate(*Window, list.items, 1);
}

pub fn free(handle: *Handle) void {
    const list = of(handle.*) orelse return;
    list.deinit(gpa);
    gpa.destroy(list);
    handle.* = null;
}
