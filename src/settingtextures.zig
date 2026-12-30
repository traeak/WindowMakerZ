//! The textures that the settings describe.
//!
//! (solid <color>)
//! (hgradient <color> <color>), also vgradient and dgradient
//! (mhgradient <color> <color> ...), also mvgradient and mdgradient
//! (igradient <color> <color> <thickness> <color> <color> <thickness>)
//! (tpixmap <file> <color>), also spixmap and cpixmap
//! (thgradient <file> <opacity> <color> <color>), also tvgradient and tdgradient

const std = @import("std");
const common = @import("common.zig");
const colors_zig = @import("x11/colors.zig");
const screens = @import("screen.zig");
const textures = @import("texture.zig");
const tr = common.tr;
const c = common.c;
const gpa = common.gpa;
const Plist = @import("base").proplist.PropList;

const Kind = enum {
    solid,
    dgradient,
    vgradient,
    hgradient,
    igradient,
    mhgradient,
    mvgradient,
    mdgradient,
    spixmap,
    cpixmap,
    tpixmap,
    thgradient,
    tvgradient,
    tdgradient,
    /// It came out of a library. This is no longer possible.
    function,

    fn named(name: []const u8) ?Kind {
        var buffer: [16]u8 = undefined;
        if (name.len > buffer.len) return null;
        return std.meta.stringToEnum(Kind, std.ascii.lowerString(&buffer, name));
    }
};

/// Warns if there is something wrong with it.
pub fn make(screen: *screens.Screen, list: *Plist) ?*textures.Texture {
    const name = list.textAt(0) orelse return null;
    const kind = Kind.named(name) orelse {
        common.warning(@src(), tr("invalid texture type %s"), .{name.ptr});
        return null;
    };
    return switch (kind) {
        .solid => {
            if (count(list) != 2) return null;
            return @ptrCast(@alignCast(textures.wTextureMakeSolid(screen, colorAt(list, 1) orelse return null)));
        },
        .hgradient => gradient(screen, list, textures.kinds.horizontal),
        .vgradient => gradient(screen, list, textures.kinds.vertical),
        .dgradient => gradient(screen, list, textures.kinds.diagonal),
        .igradient => interwoven(screen, list),
        .mhgradient => manyColors(screen, list, textures.kinds.multi_horizontal),
        .mvgradient => manyColors(screen, list, textures.kinds.multi_vertical),
        .mdgradient => manyColors(screen, list, textures.kinds.multi_diagonal),
        .spixmap => picture(screen, list, textures.placement.scale),
        .cpixmap => picture(screen, list, textures.placement.center),
        .tpixmap => picture(screen, list, textures.placement.tile),
        .thgradient => textured(screen, list, textures.kinds.textured_horizontal),
        .tvgradient => textured(screen, list, textures.kinds.textured_vertical),
        .tdgradient => textured(screen, list, textures.kinds.textured_diagonal),
        .function => {
            common.warning(@src(), "function texture support has been removed", .{});
            return null;
        },
    };
}

fn count(list: *const Plist) usize {
    return list.items().?.len;
}

fn colorAt(list: *Plist, index: usize) ?c.RColor {
    const name = list.textAt(index) orelse return null;
    var color: c.RColor = undefined;
    if (colors_zig.wParseColor(name, &color) != 0) return color;
    common.warning(@src(), tr("\"%s\" is not a valid color name"), .{name.ptr});
    return null;
}

/// Two colors, one after the other.
fn pairAt(list: *Plist, index: usize) ?[2]c.RColor {
    const first = colorAt(list, index) orelse return null;
    return .{ first, colorAt(list, index + 1) orelse return null };
}

fn gradient(screen: *screens.Screen, list: *Plist, style: c_int) ?*textures.Texture {
    if (count(list) != 3) {
        common.warning(@src(), tr("bad number of arguments in gradient specification"), .{});
        return null;
    }
    const colors = pairAt(list, 1) orelse return null;
    return @ptrCast(@alignCast(textures.wTextureMakeGradient(screen, style, &colors[0], &colors[1])));
}

fn interwoven(screen: *screens.Screen, list: *Plist) ?*textures.Texture {
    if (count(list) != 7) {
        common.warning(@src(), tr("bad number of arguments in gradient specification"), .{});
        return null;
    }
    const first = pairAt(list, 1) orelse return null;
    const first_thickness = c.atoi(list.textAt(3) orelse return null);
    const second = pairAt(list, 4) orelse return null;
    const second_thickness = c.atoi(list.textAt(6) orelse return null);
    return @ptrCast(@alignCast(textures.wTextureMakeIGradient(screen, first_thickness, &first, second_thickness, &second)));
}

fn manyColors(screen: *screens.Screen, list: *Plist, style: c_int) ?*textures.Texture {
    if (count(list) < 3) {
        common.warning(@src(), tr("too few arguments in multicolor gradient specification"), .{});
        return null;
    }
    // They belong to the texture, and there is a null behind them
    const colors = gpa.alloc([*c]c.RColor, count(list)) catch common.oom();
    @memset(colors, null);
    for (colors[0 .. colors.len - 1], 1..) |*color, i| {
        const value = colorAt(list, i) orelse {
            for (colors) |old| if (old != null) gpa.destroy(@as(*c.RColor, old));
            gpa.free(colors);
            return null;
        };
        const own = gpa.create(c.RColor) catch common.oom();
        own.* = value;
        color.* = own;
    }
    return @ptrCast(@alignCast(textures.wTextureMakeMGradient(screen, style, colors.ptr)));
}

fn picture(screen: *screens.Screen, list: *Plist, style: c_int) ?*textures.Texture {
    if (count(list) != 3) return null;
    const color = colorAt(list, 2) orelse return null;
    return @ptrCast(@alignCast(textures.wTextureMakePixmap(screen, style, list.textAt(1) orelse return null, color)));
}

fn textured(screen: *screens.Screen, list: *Plist, style: c_int) ?*textures.Texture {
    if (count(list) != 5) {
        common.warning(@src(), tr("bad number of arguments in textured gradient specification"), .{});
        return null;
    }
    const colors = pairAt(list, 3) orelse return null;
    const opacity = opacityAt(list, 2);
    const file = list.textAt(1) orelse return null;
    return @ptrCast(@alignCast(textures.wTextureMakeTGradient(screen, style, &colors[0], &colors[1], file, opacity)));
}

fn opacityAt(list: *Plist, index: usize) c_int {
    const text = list.textAt(index) orelse "";
    const opacity = c.atoi(text);
    if (text.len > 0 and opacity >= 0 and opacity <= 255) return opacity;
    common.warning(@src(), tr("bad opacity value for tgradient texture \"%s\". Should be [0..255]"), .{text.ptr});
    return 128;
}
