//! Textures: what title bars, menus and icons are filled with. A color, a gradient
//! or a picture.

const common = @import("common.zig");
const colors_zig = @import("x11/colors.zig");
const imagefile = @import("imagefile.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const Color = @import("render").Color;
const Image = @import("render").Image;

pub const Texture = struct {
    /// For where only one color is possible. If it is solid, this is the color.
    color: c.RColor,
    fill: Fill,
};

pub const Fill = union(enum) {
    solid: Solid,
    gradient: Gradient,
    multi_gradient: MultiGradient,
    interwoven: Interwoven,
    picture: Picture,
    textured_gradient: TexturedGradient,
};

/// A color, and what goes with it for raised edges.
pub const Solid = extern struct {
    normal: c.RColor,
    light: c.RColor,
    dim: c.RColor,
    dark: c.RColor,

    pub fn of(screen: *screens.Screen, color: c.RColor) Solid {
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
        return .{
            .normal = shown,
            .light = colors_zig.wShownColor(screen, light),
            .dim = colors_zig.wShownColor(screen, dim),
            .dark = .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 },
        };
    }
};

pub const Direction = enum {
    horizontal,
    vertical,
    diagonal,

    fn style(direction: Direction) c.RGradientStyle {
        return switch (direction) {
            .horizontal => c.RGRD_HORIZONTAL,
            .vertical => c.RGRD_VERTICAL,
            .diagonal => c.RGRD_DIAGONAL,
        };
    }
};

pub const Gradient = struct {
    direction: Direction,
    from: c.RColor,
    to: c.RColor,

    fn render(gradient: *const Gradient, w: c_uint, h: c_uint) ?*c.RImage {
        return c.RRenderGradient(w, h, &gradient.from, &gradient.to, gradient.direction.style());
    }
};

pub const MultiGradient = struct {
    direction: Direction,
    colors: []const c.RColor,

    fn render(gradient: *const MultiGradient, w: c_uint, h: c_uint) ?*c.RImage {
        const pointers = gpa.allocSentinel([*c]c.RColor, gradient.colors.len, null) catch common.oom();
        defer gpa.free(pointers);
        for (pointers, gradient.colors) |*pointer, *color| pointer.* = @constCast(color);
        return c.RRenderMultiGradient(w, h, pointers.ptr, gradient.direction.style());
    }
};

/// Two gradients that take turns.
pub const Interwoven = struct {
    colors: [2][2]c.RColor,
    thickness: [2]c_int,
};

pub const Picture = struct {
    image: *c.RImage,
    placement: Placement,
};

/// Of a picture that has another size.
pub const Placement = enum { tile, scale, center };

/// A gradient on a picture.
pub const TexturedGradient = struct {
    gradient: Gradient,
    image: *c.RImage,
    opacity: c_int,
};

/// The edges of what is made of a texture.
pub const Relief = enum { flat, icon, menu_entry };

pub fn wTextureMakeSolid(screen: *screens.Screen, color: c.RColor) *Texture {
    const solid: Solid = .of(screen, color);
    return create(solid.normal, .{ .solid = solid });
}

pub fn wTextureMakeGradient(screen: *screens.Screen, gradient: Gradient) *Texture {
    return create(between(screen, &gradient.from, &gradient.to), .{ .gradient = gradient });
}

pub fn wTextureMakeIGradient(screen: *screens.Screen, woven: Interwoven) *Texture {
    const main = &woven.colors[if (woven.thickness[0] >= woven.thickness[1]) 0 else 1];
    return create(between(screen, &main[0], &main[1]), .{ .interwoven = woven });
}

/// `color` is for where there is no gradient. The colors belong to the texture then.
pub fn wTextureMakeMGradient(screen: *screens.Screen, color: c.RColor, gradient: MultiGradient) *Texture {
    return create(colors_zig.wShownColor(screen, color), .{ .multi_gradient = gradient });
}

/// Returns null if there is no such picture.
pub fn wTextureMakePixmap(screen: *screens.Screen, placement: Placement, name: [*:0]const u8, color: c.RColor) ?*Texture {
    const image = load(screen, name) orelse return null;
    return create(colors_zig.wShownColor(screen, color), .{ .picture = .{ .image = image, .placement = placement } });
}

/// Returns null if there is no such picture.
pub fn wTextureMakeTGradient(screen: *screens.Screen, gradient: Gradient, name: [*:0]const u8, opacity: c_int) ?*Texture {
    const image = load(screen, name) orelse return null;
    return create(between(screen, &gradient.from, &gradient.to), .{
        .textured_gradient = .{ .gradient = gradient, .image = image, .opacity = opacity },
    });
}

fn create(color: c.RColor, fill: Fill) *Texture {
    const texture = gpa.create(Texture) catch common.oom();
    texture.* = .{ .color = color, .fill = fill };
    return texture;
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
    switch (texture.fill) {
        .picture => |picture| c.RReleaseImage(picture.image),
        .textured_gradient => |textured| c.RReleaseImage(textured.image),
        .multi_gradient => |gradient| gpa.free(gradient.colors),
        .solid, .gradient, .interwoven => {},
    }
    gpa.destroy(texture);
}

/// Returns null if there is no memory for an image of that size.
pub fn wTextureRenderImage(texture: *const Texture, width: c_int, height: c_int, relief: Relief) ?*c.RImage {
    const w: c_uint = @bitCast(width);
    const h: c_uint = @bitCast(height);
    const image = render(texture, w, h) orelse gray: {
        common.warning(@src(), tr("could not render texture: %s"), .{c.RMessageForError(c.RErrorCode)});
        break :gray plain(w, h, .{ .red = 190, .green = 190, .blue = 190, .alpha = 255 }) orelse {
            common.warning(@src(), tr("could not allocate image buffer"), .{});
            return null;
        };
    };
    switch (relief) {
        .flat => {},
        .icon => c.RBevelImage(image, c.RBEV_RAISED3),
        .menu_entry => drawEntryEdges(@ptrCast(image)),
    }
    return image;
}

fn render(texture: *const Texture, w: c_uint, h: c_uint) ?*c.RImage {
    switch (texture.fill) {
        .solid => |solid| return plain(w, h, solid.normal),
        .gradient => |*gradient| return gradient.render(w, h),
        .multi_gradient => |*gradient| return gradient.render(w, h),
        .interwoven => |woven| {
            var colors = woven.colors;
            return c.RRenderInterwovenGradient(w, h, &colors[0], woven.thickness[0], &colors[1], woven.thickness[1]);
        },
        .picture => |picture| return switch (picture.placement) {
            .tile => c.RMakeTiledImage(picture.image, w, h),
            .center => c.RMakeCenteredImage(picture.image, w, h, &texture.color),
            .scale => c.RScaleImage(picture.image, w, h),
        },
        .textured_gradient => |*textured| {
            const image = c.RMakeTiledImage(textured.image, w, h) orelse return null;
            const gradient = textured.gradient.render(w, h) orelse {
                c.RReleaseImage(image);
                return null;
            };
            defer c.RReleaseImage(gradient);
            c.RCombineImagesWithOpaqueness(image, gradient, textured.opacity);
            return image;
        },
    }
}

fn plain(w: c_uint, h: c_uint, color: c.RColor) ?*c.RImage {
    const image = c.RCreateImage(w, h, c.False) orelse return null;
    c.RClearImage(image, &color);
    return image;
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
