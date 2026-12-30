//! Textures: what title bars, menus and icons are filled with. A color, a gradient
//! or a picture.

const std = @import("std");
const common = @import("common.zig");
const colors_zig = @import("x11/colors.zig");
const imagefile = @import("imagefile.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const render = @import("render");
const Color = render.Color;
const Image = render.Image;

/// All of them begin with the kind and a color.
pub const Texture = extern union {
    any: Any,
    solid: Solid,
    gradient: Gradient,
    igradient: Interwoven,
    mgradient: MultiGradient,
    pixmap: Picture,
    tgradient: TexturedGradient,
};

/// What all of them have.
pub const Any = extern struct {
    /// See kinds.
    type: c_short,
    subtype: u8,
    color: c.RColor,
};

pub const Solid = extern struct {
    type: c_short,
    subtype: u8,
    normal: c.RColor,
    light: c.RColor,
    dim: c.RColor,
    dark: c.RColor,
};

pub const Gradient = extern struct {
    type: c_short,
    subtype: u8,
    normal: c.RColor,
    color1: c.RColor,
    color2: c.RColor,
};

pub const MultiGradient = extern struct {
    type: c_short,
    subtype: u8,
    normal: c.RColor,
    colors: [*c][*c]c.RColor,
};

pub const Interwoven = extern struct {
    type: c_short,
    dummy: u8,
    normal: c.RColor,
    colors1: [2]c.RColor,
    colors2: [2]c.RColor,
    thickness1: c_int,
    thickness2: c_int,
};

pub const Picture = extern struct {
    type: c_short,
    subtype: u8,
    normal: c.RColor,
    pixmap: [*c]c.RImage,
};

pub const TexturedGradient = extern struct {
    type: c_short,
    subtype: u8,
    normal: c.RColor,
    color1: c.RColor,
    color2: c.RColor,
    pixmap: [*c]c.RImage,
    opacity: c_int,
};

pub const reliefs = struct {
    pub const raised: c_int = 0;
    pub const flat: c_int = 2;
    pub const icon: c_int = 4;
    pub const menu_entry: c_int = 6;
    pub const border_mask: c_int = 1;
};

/// Those with the lowest bit can have a relief.
pub const kinds = struct {
    pub const solid: c_int = 1 << 1 | reliefs.border_mask;
    pub const horizontal: c_int = 1 << 2 | reliefs.border_mask;
    pub const vertical: c_int = 1 << 3 | reliefs.border_mask;
    pub const diagonal: c_int = 1 << 4 | reliefs.border_mask;
    pub const multi_horizontal: c_int = 1 << 5 | reliefs.border_mask;
    pub const multi_vertical: c_int = 1 << 6 | reliefs.border_mask;
    pub const multi_diagonal: c_int = 1 << 7 | reliefs.border_mask;
    pub const interwoven: c_int = 1 << 8 | reliefs.border_mask;
    pub const pixmap: c_int = 1 << 10;
    pub const textured_horizontal: c_int = 1 << 11 | reliefs.border_mask;
    pub const textured_vertical: c_int = 1 << 12 | reliefs.border_mask;
    pub const textured_diagonal: c_int = 1 << 13 | reliefs.border_mask;
};

/// Of a picture that has another size.
pub const placement = struct {
    pub const tile: c_int = 2;
    pub const scale: c_int = 4;
    pub const center: c_int = 6;
};

pub fn wTextureMakeSolid(screen: *screens.Screen, color: c.RColor) *Solid {
    const shown = colors_zig.wShownColor(screen, color);
    var light = shown;
    var dim = shown;
    if (shown.red == 0 and shown.green == 0 and shown.blue == 0) {
        light = .{ .red = 0xb6, .green = 0xb6, .blue = 0xb6, .alpha = shown.alpha };
        dim = .{ .red = 0x61, .green = 0x61, .blue = 0x61, .alpha = shown.alpha };
    } else {
        var hsv: c.RHSVColor = undefined;
        c.RRGBtoHSV(&shown, &hsv);
        const value = hsv.value;
        hsv.value = @intCast(@min(255, @as(u32, value) * 16 / 10));
        c.RHSVtoRGB(&hsv, &light);
        hsv.value = value / 2;
        c.RHSVtoRGB(&hsv, &dim);
    }
    return create("solid", .{
        .type = kinds.solid,
        .normal = shown,
        .light = colors_zig.wShownColor(screen, light),
        .dim = colors_zig.wShownColor(screen, dim),
        .dark = c.RColor{ .red = 0, .green = 0, .blue = 0, .alpha = 255 },
    });
}

pub fn wTextureMakeGradient(screen: *screens.Screen, style: c_int, from: *const c.RColor, to: *const c.RColor) *Gradient {
    return create("gradient", .{
        .type = @as(c_short, @intCast(style)),
        .normal = between(screen, from, to),
        .color1 = from.*,
        .color2 = to.*,
    });
}

pub fn wTextureMakeIGradient(screen: *screens.Screen, thickness1: c_int, colors1: *const [2]c.RColor, thickness2: c_int, colors2: *const [2]c.RColor) *Interwoven {
    const main = if (thickness1 >= thickness2) colors1 else colors2;
    return create("igradient", .{
        .type = kinds.interwoven,
        .normal = between(screen, &main[0], &main[1]),
        .colors1 = colors1.*,
        .colors2 = colors2.*,
        .thickness1 = thickness1,
        .thickness2 = thickness2,
    });
}

/// The first color is for where there is no gradient. The list ends with null; it
/// belongs to the texture then.
pub fn wTextureMakeMGradient(screen: *screens.Screen, style: c_int, colors: [*c][*c]c.RColor) *MultiGradient {
    return create("mgradient", .{
        .type = @as(c_short, @intCast(style)),
        .normal = colors_zig.wShownColor(screen, colors[0].*),
        .colors = colors,
    });
}

/// Returns null if there is no such picture.
pub fn wTextureMakePixmap(screen: *screens.Screen, style: c_int, name: [*:0]const u8, color: c.RColor) ?*Picture {
    const picture = load(screen, name) orelse return null;
    return create("pixmap", .{
        .type = kinds.pixmap,
        .subtype = @as(u8, @intCast(style)),
        .normal = colors_zig.wShownColor(screen, color),
        .pixmap = picture,
    });
}

/// A gradient on a picture. Returns null if there is no such picture.
pub fn wTextureMakeTGradient(screen: *screens.Screen, style: c_int, from: *const c.RColor, to: *const c.RColor, name: [*:0]const u8, opacity: c_int) ?*TexturedGradient {
    const picture = load(screen, name) orelse return null;
    return create("tgradient", .{
        .type = @as(c_short, @intCast(style)),
        .normal = between(screen, from, to),
        .color1 = from.*,
        .color2 = to.*,
        .pixmap = picture,
        .opacity = opacity,
    });
}

/// All kinds take the same space.
fn create(comptime kind: []const u8, values: anytype) *@FieldType(Texture, kind) {
    const texture = gpa.create(Texture) catch common.oom();
    texture.* = @unionInit(Texture, kind, std.mem.zeroInit(@FieldType(Texture, kind), values));
    return &@field(texture, kind);
}

/// The color in the middle.
fn between(screen: *screens.Screen, a: *const c.RColor, b: *const c.RColor) c.RColor {
    return colors_zig.wShownColor(screen, .{
        .red = middle(a.red, b.red),
        .green = middle(a.green, b.green),
        .blue = middle(a.blue, b.blue),
        .alpha = 255,
    });
}

fn middle(a: u8, b: u8) u8 {
    return @intCast((@as(u32, a) + b) / 2);
}

fn load(screen: *screens.Screen, name: [*:0]const u8) ?*c.RImage {
    const file = imagefile.FindImage(preferences.pixmap_path, name) orelse {
        common.warning(@src(), tr("image file \"%s\" used as texture could not be found."), .{name});
        return null;
    };
    defer common.free(file);
    return c.RLoadImage(screen.rcontext, file, 0) orelse {
        common.warning(@src(), tr("could not load texture pixmap \"%s\":%s"), .{ file, c.RMessageForError(c.RErrorCode) });
        return null;
    };
}

pub fn wTextureDestroy(texture: *Texture) void {
    switch (texture.any.type) {
        kinds.pixmap => c.RReleaseImage(texture.pixmap.pixmap),
        kinds.textured_horizontal, kinds.textured_vertical, kinds.textured_diagonal => c.RReleaseImage(texture.tgradient.pixmap),
        kinds.multi_horizontal, kinds.multi_vertical, kinds.multi_diagonal => {
            const colors = texture.mgradient.colors;
            var i: usize = 0;
            while (colors[i] != null) : (i += 1) common.free(colors[i]);
            common.free(colors);
        },
        else => {},
    }
    gpa.destroy(texture);
}

/// Returns null if there is no memory for an image of that size.
pub fn wTextureRenderImage(texture: *Texture, width: c_int, height: c_int, relief: c_int) ?*c.RImage {
    const w: c_uint = @bitCast(width);
    const h: c_uint = @bitCast(height);
    const image = fill(texture, w, h) orelse gray: {
        common.warning(@src(), tr("could not render texture: %s"), .{c.RMessageForError(c.RErrorCode)});
        break :gray plain(w, h, .{ .red = 190, .green = 190, .blue = 190, .alpha = 255 }) orelse {
            common.warning(@src(), tr("could not allocate image buffer"), .{});
            return null;
        };
    };
    switch (relief) {
        reliefs.raised => c.RBevelImage(image, c.RBEV_RAISED2),
        reliefs.icon => c.RBevelImage(image, c.RBEV_RAISED3),
        reliefs.menu_entry => drawEntryEdges(@ptrCast(image)),
        else => {},
    }
    return image;
}

fn fill(texture: *Texture, w: c_uint, h: c_uint) ?*c.RImage {
    const kind = texture.any.type;
    switch (kind) {
        kinds.solid => return plain(w, h, texture.solid.normal),
        kinds.pixmap => {
            const picture = texture.pixmap.pixmap;
            return switch (texture.pixmap.subtype) {
                placement.tile => c.RMakeTiledImage(picture, w, h),
                placement.center => c.RMakeCenteredImage(picture, w, h, &texture.pixmap.normal),
                else => c.RScaleImage(picture, w, h),
            };
        },
        kinds.interwoven => {
            const woven = &texture.igradient;
            return c.RRenderInterwovenGradient(w, h, &woven.colors1, woven.thickness1, &woven.colors2, woven.thickness2);
        },
        kinds.horizontal, kinds.vertical, kinds.diagonal => {
            return c.RRenderGradient(w, h, &texture.gradient.color1, &texture.gradient.color2, direction(kind));
        },
        kinds.multi_horizontal, kinds.multi_vertical, kinds.multi_diagonal => {
            return c.RRenderMultiGradient(w, h, texture.mgradient.colors + 1, direction(kind));
        },
        kinds.textured_horizontal, kinds.textured_vertical, kinds.textured_diagonal => {
            const image = c.RMakeTiledImage(texture.tgradient.pixmap, w, h) orelse return null;
            const gradient = c.RRenderGradient(w, h, &texture.tgradient.color1, &texture.tgradient.color2, direction(kind)) orelse {
                c.RReleaseImage(image);
                return null;
            };
            defer c.RReleaseImage(gradient);
            c.RCombineImagesWithOpaqueness(image, gradient, texture.tgradient.opacity);
            return image;
        },
        else => {
            _ = c.puts("ERROR in wTextureRenderImage()");
            return null;
        },
    }
}

fn plain(w: c_uint, h: c_uint, color: c.RColor) ?*c.RImage {
    const image = c.RCreateImage(w, h, c.False) orelse return null;
    c.RClearImage(image, &color);
    return image;
}

fn direction(kind: c_short) c.RGradientStyle {
    return switch (kind) {
        kinds.horizontal, kinds.multi_horizontal, kinds.textured_horizontal => c.RGRD_HORIZONTAL,
        kinds.vertical, kinds.multi_vertical, kinds.textured_vertical => c.RGRD_VERTICAL,
        else => c.RGRD_DIAGONAL,
    };
}

/// Makes an entry of a menu stand out.
fn drawEntryEdges(image: *Image) void {
    const w = image.width;
    const h = image.height;
    const light: Color = .{ .red = 80, .green = 80, .blue = 80, .alpha = 0 };
    const dark: Color = .{ .red = 40, .green = 40, .blue = 40, .alpha = 0 };
    image.line(.add, 1, 0, w - 2, 0, light);
    image.line(.add, 0, 0, 0, h - 1, light);
    image.line(.subtract, w - 1, 0, w - 1, h - 1, dark);
    image.line(.subtract, 1, h - 2, w - 2, h - 2, dark);
    image.line(.normal, 0, h - 1, w - 1, h - 1, .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 });
}
