//! What styles and themes consist of.

const std = @import("std");
const common = @import("common.zig");
const plist = @import("plist.zig");
const c = common.c;

/// The settings that are cursors
pub const cursors = [_][:0]const u8{
    "NormalCursor",
    "ArrowCursor",
    "MoveCursor",
    "ResizeCursor",
    "TopLeftResizeCursor",
    "TopRightResizeCursor",
    "BottomLeftResizeCursor",
    "BottomRightResizeCursor",
    "VerticalResizeCursor",
    "HorizontalResizeCursor",
    "WaitCursor",
    "QuestionCursor",
    "TextCursor",
    "SelectCursor",
};

pub fn isIn(names: []const [:0]const u8, name: []const u8) bool {
    for (names) |known| if (std.ascii.eqlIgnoreCase(known, name)) return true;
    return false;
}

const files = std.StaticStringMapWithEql([]const c_int, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
    .{ "tpixmap", &.{1} },
    .{ "spixmap", &.{1} },
    .{ "cpixmap", &.{1} },
    .{ "mpixmap", &.{1} },
    .{ "fpixmap", &.{1} },
    .{ "tdgradient", &.{1} },
    .{ "tvgradient", &.{1} },
    .{ "thgradient", &.{1} },
    // A cursor and its mask
    .{ "bitmap", &.{ 1, 2 } },
});

/// Which items of a texture or cursor are files. Other values have none.
pub fn filesIn(value: *plist.PropList) []const c_int {
    if (c.WMIsPLArray(value) == 0 or c.WMGetPropListItemCount(value) <= 2) return &.{};
    return files.get(plist.textOf(plist.at(value, 0)) orelse return &.{}) orelse &.{};
}
