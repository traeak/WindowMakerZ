//! What the texture panel and the list of textures share: colors, gradients and property lists.

const std = @import("std");
const common = @import("common.zig");
const render = @import("render");
const c = common.c;

pub const Direction = enum {
    vertical,
    horizontal,
    diagonal,

    fn style(direction: Direction) c.RGradientStyle {
        return switch (direction) {
            .vertical => c.RVerticalGradient,
            .horizontal => c.RHorizontalGradient,
            .diagonal => c.RDiagonalGradient,
        };
    }

    /// In the names of the textures. Null for other letters.
    pub fn of(char: u8) ?Direction {
        return switch (std.ascii.toLower(char)) {
            'v' => .vertical,
            'h' => .horizontal,
            'd' => .diagonal,
            else => null,
        };
    }
};

/// Takes what a function of the library has created.
pub fn made(image: ?*c.RImage) *render.Image {
    return @ptrCast(image orelse common.oom());
}

pub fn gradient(w: i32, h: i32, from: c.RColor, to: c.RColor, direction: Direction) *render.Image {
    return made(c.RRenderGradient(@intCast(w), @intCast(h), &from, &to, direction.style()));
}

/// There has to be at least one color.
pub fn multiGradient(w: i32, h: i32, colors: []const c.RColor, direction: Direction) *render.Image {
    const pointers = common.gpa.alloc([*c]c.RColor, colors.len + 1) catch common.oom();
    defer common.gpa.free(pointers);
    for (pointers[0..colors.len], colors) |*pointer, *color| pointer.* = @constCast(color);
    pointers[colors.len] = null;
    return made(c.RRenderMultiGradient(@intCast(w), @intCast(h), pointers.ptr, direction.style()));
}

/// With the one above on it, which has the same size.
pub fn combine(image: *render.Image, above: *render.Image, opacity: c_int) void {
    c.RCombineImagesWithOpaqueness(@ptrCast(image), @ptrCast(above), opacity);
}

pub fn colorOf(color: *c.WMColor) c.RColor {
    return .{
        .red = @truncate(c.WMRedComponentOfColor(color) >> 8),
        .green = @truncate(c.WMGreenComponentOfColor(color) >> 8),
        .blue = @truncate(c.WMBlueComponentOfColor(color) >> 8),
        .alpha = 255,
    };
}

/// The text at this place of an array. Null if there is none.
pub fn textAt(array: *c.WMPropList, index: usize) ?[:0]const u8 {
    const item = c.WMGetFromPLArray(array, @intCast(index)) orelse return null;
    if (c.WMIsPLString(item) == 0) return null;
    return std.mem.span(@as([*:0]const u8, c.WMGetFromPLString(item)));
}

pub fn listOf(texts: []const [*:0]const u8) *c.WMPropList {
    const array = c.WMCreatePLArray(@as(?*c.WMPropList, null), @as(?*c.WMPropList, null)).?;
    for (texts) |text| append(array, text);
    return array;
}

pub fn append(array: *c.WMPropList, text: [*:0]const u8) void {
    const item = c.WMCreatePLString(text);
    defer c.WMReleasePropList(item);
    c.WMAddToPLArray(array, item);
}
