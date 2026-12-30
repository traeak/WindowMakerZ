//! What the Zig files of the window manager share.

const std = @import("std");
const base = @import("base");
const builtin = @import("builtin");

/// The C libraries and the settings of the build.
pub const c = @import("c");
pub const cast = @import("cast").cast;
const menus = @import("menu.zig");
const windows = @import("window.zig");

/// C code may free this memory with free().
pub const gpa = std.heap.c_allocator;

pub fn oom() noreturn {
    fatal(@src(), "out of memory", .{});
    std.process.exit(1);
}

/// Frees what a library or a structure has, which does not say how long it is. It may
/// also be null.
pub fn free(memory: anytype) void {
    std.c.free(@ptrCast(@constCast(memory)));
}

/// Filled with zeros, like the structures below. All of these end the window manager in order
/// if there is no memory left.
pub fn allocate(comptime Item: type, count: usize) []Item {
    const items = gpa.alloc(Item, count) catch base.exhausted();
    @memset(items, std.mem.zeroes(Item));
    return items;
}

pub fn create(comptime Item: type) *Item {
    const item = gpa.create(Item) catch base.exhausted();
    item.* = std.mem.zeroes(Item);
    return item;
}

/// A longer list for a structure. What is new has no value yet.
pub fn grow(list: anytype, count: c_int) @TypeOf(list) {
    const size = @sizeOf(std.meta.Child(@TypeOf(list))) * cast(usize, count);
    return @ptrCast(@alignCast(std.c.realloc(@ptrCast(list), size) orelse base.exhausted()));
}

/// Keeps a window or an app icon in memory, also when it is destroyed meanwhile.
pub fn retain(object: anytype) void {
    object.references += 1;
}

/// Frees it if nobody else needs it.
pub fn release(object: anytype) void {
    object.references -= 1;
    if (object.references == 0) gpa.destroy(object);
}

/// For a structure. Free it with free().
pub fn copyText(text: [*:0]const u8) [*:0]u8 {
    return base.dupe(std.mem.span(text)).ptr;
}

/// Copies as much as fits, with the zero and without half letters at the end.
pub const cut = base.cut;
pub const sleep = base.sleep;

extern "c" fn gettext(text: [*:0]const u8) [*:0]const u8;

/// Translates a message.
pub const tr = gettext;

extern "c" fn dgettext(domain: [*:0]const u8, text: [*:0]const u8) [*:0]const u8;

/// For those that WINGs has as well, with its translations.
pub fn wingsText(text: [*:0]const u8) [*:0]const u8 {
    return dgettext("WINGs", text);
}

/// The format and the arguments are those of printf().
pub fn message(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, .message, format, args);
}

pub fn warning(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, .warning, format, args);
}

pub fn err(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, .@"error", format, args);
}

pub fn fatal(src: std.builtin.SourceLocation, format: [*:0]const u8, args: anytype) void {
    send(src, .fatal, format, args);
}

/// What the user wants matters more than what the program wants.
pub fn hasAttribute(window: *const windows.Window, comptime name: []const u8) bool {
    return if (@field(window.defined_user_flags, name)) @field(window.user_flags, name) else @field(window.client_flags, name);
}

/// It is on all workspaces.
pub fn isOmnipresent(window: *const windows.Window) bool {
    return window.flags.omnipresent or hasAttribute(window, "omnipresent");
}

/// A menu that became narrower may be out of reach on the left.
pub fn keepMenuReachable(menu: *menus.Menu) void {
    const leftmost = menu.frame.*.top_width + 5 - cast(c_int, menu.frame.*.core.*.width);
    if (menu.frame_x < leftmost) menus.wMenuMove(menu, leftmost, menu.frame_y, c.False);
}

pub fn isMovable(window: *const windows.Window) bool {
    return !hasAttribute(window, "no_movable") and !window.flags.fullscreen;
}

pub fn isResizable(window: *const windows.Window) bool {
    return !hasAttribute(window, "no_resizable") and !window.flags.fullscreen;
}

pub fn hasTitlebar(window: *const windows.Window) bool {
    return !hasAttribute(window, "no_titlebar") and !window.flags.fullscreen;
}

pub fn hasResizebar(window: *const windows.Window) bool {
    return !hasAttribute(window, "no_resizebar") and !window.flags.fullscreen;
}

pub fn hasBorder(window: *const windows.Window) bool {
    return !hasAttribute(window, "no_border") and !window.flags.fullscreen;
}

fn send(src: std.builtin.SourceLocation, kind: base.message.Kind, format: [*:0]const u8, args: anytype) void {
    @call(.auto, base.message.send, .{ src.fn_name.ptr, src.file.ptr, cast(c_int, src.line), kind, format } ++ args);
}
