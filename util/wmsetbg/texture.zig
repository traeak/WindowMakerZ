//! A background: a color, a gradient or a picture, as it is written in the settings.

const std = @import("std");
const common = @import("../common.zig");
const fit_file = @import("fit.zig");
const View = @import("view.zig").View;
const reason = @import("view.zig").reason;
const Fit = fit_file.Fit;
const Span = fit_file.Span;
const c = common.c;
const gpa = common.gpa;

pub const Texture = struct {
    /// So many workspaces have it.
    users: usize = 0,
    /// What it was made from
    text: [:0]const u8,
    /// If it has only one
    color: ?c_ulong = null,
    pixmap: c.Pixmap,
    width: c_int,
    height: c_int,

    /// Says what is wrong if it returns nothing.
    pub fn create(view: *const View, dirs: [*:0]const u8, text: [*:0]const u8) ?*Texture {
        const list: ?*c.WMPropList = c.WMCreatePropListFromDescription(text);
        defer if (list) |known| c.WMReleasePropList(known);
        const parser: Parser = .{ .view = view, .dirs = dirs, .text = text, .list = list };
        const texture = gpa.create(Texture) catch common.oom();
        texture.* = parser.parse() catch {
            gpa.destroy(texture);
            return null;
        };
        return texture;
    }

    pub fn destroy(texture: *Texture, view: *const View) void {
        if (texture.color) |color| {
            const is_shared = color == c.XBlackPixel(view.display, view.number) or color == c.XWhitePixel(view.display, view.number);
            var pixel = color;
            if (!is_shared) _ = c.XFreeColors(view.display, view.colormap, &pixel, 1, 0);
        }
        _ = c.XFreePixmap(view.display, texture.pixmap);
        gpa.free(texture.text);
        gpa.destroy(texture);
    }
};

const Direction = enum { horizontal, vertical, diagonal };

const Kind = union(enum) {
    solid,
    gradient: Direction,
    /// With any number of colors
    gradient_of_many: Direction,
    /// Over tiles
    gradient_with_picture: Direction,
    picture: Fit,
    /// From a program library. No longer there, but some settings may still have it.
    function,
};

const kinds = std.StaticStringMapWithEql(Kind, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
    .{ "solid", .solid },
    .{ "hgradient", Kind{ .gradient = .horizontal } },
    .{ "vgradient", Kind{ .gradient = .vertical } },
    .{ "dgradient", Kind{ .gradient = .diagonal } },
    .{ "mhgradient", Kind{ .gradient_of_many = .horizontal } },
    .{ "mvgradient", Kind{ .gradient_of_many = .vertical } },
    .{ "mdgradient", Kind{ .gradient_of_many = .diagonal } },
    .{ "thgradient", Kind{ .gradient_with_picture = .horizontal } },
    .{ "tvgradient", Kind{ .gradient_with_picture = .vertical } },
    .{ "tdgradient", Kind{ .gradient_with_picture = .diagonal } },
    .{ "cpixmap", Kind{ .picture = .center } },
    .{ "spixmap", Kind{ .picture = .scale } },
    .{ "mpixmap", Kind{ .picture = .inside } },
    .{ "fpixmap", Kind{ .picture = .fill } },
    .{ "tpixmap", Kind{ .picture = .tile } },
    .{ "function", .function },
});

const Told = error{Told};

const Parser = struct {
    view: *const View,
    dirs: [*:0]const u8,
    text: [*:0]const u8,
    list: ?*c.WMPropList,

    fn parse(parser: Parser) Told!Texture {
        const list = parser.list orelse return parser.unparsed();
        if (c.WMIsPLArray(list) == 0 or c.WMGetPropListItemCount(list) < 2) return parser.unparsed();
        const kind = kinds.get(std.mem.span(try parser.item(0))) orelse {
            common.warning(@src(), "invalid texture type %s", .{parser.text});
            return error.Told;
        };
        return switch (kind) {
            .solid => parser.solid(),
            .gradient => |direction| parser.gradient(direction),
            .gradient_of_many => |direction| parser.gradientOfMany(direction),
            .gradient_with_picture => |direction| parser.gradientWithPicture(direction),
            .picture => |fit| parser.picture(fit),
            .function => {
                common.warning(@src(), "function texture support has been removed", .{});
                return error.Told;
            },
        };
    }

    // What is in the list

    fn unparsed(parser: Parser) Told {
        common.warning(@src(), "could not parse texture %s", .{parser.text});
        return error.Told;
    }

    fn item(parser: Parser, index: c_int) Told![*:0]const u8 {
        const value: ?*c.WMPropList = c.WMGetFromPLArray(parser.list, index);
        if (c.WMIsPLString(value) == 0) return parser.unparsed();
        return c.WMGetFromPLString(value);
    }

    fn color(parser: Parser, index: c_int) Told!c.XColor {
        const name = try parser.item(index);
        var result: c.XColor = undefined;
        if (c.XParseColor(parser.view.display, parser.view.colormap, name, &result) == 0) {
            common.warning(@src(), "could not parse color %s in texture %s", .{ name, parser.text });
            return error.Told;
        }
        return result;
    }

    fn rgb(parser: Parser, index: c_int) Told!c.RColor {
        return rgbOf(try parser.color(index));
    }

    fn image(parser: Parser, file: [*:0]const u8) Told!*c.RImage {
        const path: [*:0]u8 = if (c.access(file, c.F_OK) == 0) c.wstrdup(file) else c.wfindfile(parser.dirs, file) orelse {
            common.warning(@src(), "%s:could not find image file used in texture", .{file});
            return error.Told;
        };
        defer c.wfree(path);
        return c.RLoadImage(parser.view.context, path, 0) orelse {
            common.warning(@src(), "%s:could not load image file used in texture:%s", .{ path, reason() });
            return error.Told;
        };
    }

    // The kinds

    fn solid(parser: Parser) Told!Texture {
        const view = parser.view;
        var wanted = try parser.color(1);
        _ = c.XAllocColor(view.display, view.colormap, &wanted);
        const size = 8;
        const pixmap = view.newPixmap(size, size);
        view.fill(pixmap, wanted.pixel, size, size);
        return parser.finished(pixmap, size, size, wanted.pixel);
    }

    fn gradient(parser: Parser, direction: Direction) Told!Texture {
        const from = try parser.rgb(1);
        const to = try parser.rgb(2);
        const width, const height = parser.sizeOf(direction, 32, 32);
        return parser.drawn(c.RRenderGradient(width, height, &from, &to, styleOf(direction)) orelse return badGradient());
    }

    /// The first color was for screens with a palette.
    fn gradientOfMany(parser: Parser, direction: Direction) Told!Texture {
        const count: usize = @intCast(c.WMGetPropListItemCount(parser.list) - 2);
        const colors = gpa.alloc(c.RColor, count) catch common.oom();
        defer gpa.free(colors);
        const pointers = gpa.allocSentinel(?*c.RColor, count, null) catch common.oom();
        defer gpa.free(pointers);
        for (colors, pointers, 2..) |*one, *pointer, i| {
            one.* = try parser.rgb(@intCast(i));
            pointer.* = one;
        }
        const width, const height = parser.sizeOf(direction, 32, 32);
        return parser.drawn(c.RRenderMultiGradient(width, height, @ptrCast(pointers.ptr), styleOf(direction)) orelse return badGradient());
    }

    fn gradientWithPicture(parser: Parser, direction: Direction) Told!Texture {
        const file = try parser.item(1);
        const opacity = c.atoi(try parser.item(2));
        const from = try parser.rgb(3);
        const to = try parser.rgb(4);

        const tile = try parser.image(file);
        defer c.RReleaseImage(tile);
        const view = parser.view;
        const width, const height = parser.sizeOf(direction, @min(tile.width, view.width), @min(tile.height, view.height));
        const over = c.RRenderGradient(width, height, &from, &to, styleOf(direction)) orelse return badPicture();
        defer c.RReleaseImage(over);
        const tiles = c.RMakeTiledImage(tile, width, height) orelse return badPicture();
        c.RCombineImagesWithOpaqueness(tiles, over, opacity);
        return parser.drawn(tiles);
    }

    fn picture(parser: Parser, fit: Fit) Told!Texture {
        const view = parser.view;
        const loaded = try parser.image(try parser.item(1));
        defer c.RReleaseImage(loaded);

        var behind = try parser.color(2);
        const visible = rgbOf(behind);
        if (c.XAllocColor(view.display, view.colormap, &behind) == 0) _ = c.RGetClosestXColor(view.context, &visible, &behind);
        // If it is transparent
        c.RCombineImageWithColor(loaded, &visible);

        if (fit == .tile) return parser.finished(try parser.converted(loaded), loaded.width, loaded.height, null);

        const pixmap = view.newPixmap(view.width, view.height);
        view.fill(pixmap, behind.pixel, view.width, view.height);
        for (view.monitors) |monitor| put(view, pixmap, loaded, fit, monitor);
        return parser.finished(pixmap, view.width, view.height, null);
    }

    // Results

    /// A gradient only needs to be as wide as its steps, because it is repeated.
    fn sizeOf(parser: Parser, direction: Direction, width: c_int, height: c_int) struct { c_uint, c_uint } {
        return .{
            @intCast(if (direction == .vertical) width else parser.view.width),
            @intCast(if (direction == .horizontal) height else parser.view.height),
        };
    }

    /// Frees the image.
    fn drawn(parser: Parser, result: *c.RImage) Told!Texture {
        defer c.RReleaseImage(result);
        return parser.finished(try parser.converted(result), result.width, result.height, null);
    }

    fn converted(parser: Parser, result: *c.RImage) Told!c.Pixmap {
        return convert(parser.view, result) orelse error.Told;
    }

    fn finished(parser: Parser, pixmap: c.Pixmap, width: c_int, height: c_int, pixel: ?c_ulong) Texture {
        const text = gpa.dupeSentinel(u8, std.mem.span(parser.text), 0) catch common.oom();
        return .{ .text = text, .color = pixel, .pixmap = pixmap, .width = width, .height = height };
    }
};

fn rgbOf(color: c.XColor) c.RColor {
    return .{ .red = @truncate(color.red >> 8), .green = @truncate(color.green >> 8), .blue = @truncate(color.blue >> 8), .alpha = 0 };
}

fn styleOf(direction: Direction) c.RGradientStyle {
    return switch (direction) {
        .horizontal => c.RHorizontalGradient,
        .vertical => c.RVerticalGradient,
        .diagonal => c.RDiagonalGradient,
    };
}

fn badGradient() Told {
    common.warning(@src(), "could not render gradient texture:%s", .{reason()});
    return error.Told;
}

fn badPicture() Told {
    common.warning(@src(), "could not render texture:%s", .{reason()});
    return error.Told;
}

fn convert(view: *const View, image: *c.RImage) ?c.Pixmap {
    var pixmap: c.Pixmap = undefined;
    if (c.RConvertImage(view.context, image, &pixmap) != 0) return pixmap;
    common.warning(@src(), "could not convert texture:%s", .{reason()});
    return null;
}

/// Draws the picture on this monitor. The background stays there if it fails.
fn put(view: *const View, pixmap: c.Pixmap, picture: *c.RImage, fit: Fit, monitor: c.WMRect) void {
    const area: [2]c_int = .{ @intCast(monitor.size.width), @intCast(monitor.size.height) };
    const size = fit_file.scaledSize(fit, .{ picture.width, picture.height }, area);
    const is_scaled = size[0] != picture.width or size[1] != picture.height;
    const image: *c.RImage = if (is_scaled) scaled: {
        const scale = if (view.options.smooth) &c.RSmoothScaleImage else &c.RScaleImage;
        break :scaled scale(picture, @intCast(size[0]), @intCast(size[1])) orelse
            return common.warning(@src(), "could not scale image:%s", .{reason()});
    } else picture;
    defer if (is_scaled) c.RReleaseImage(image);

    const source = convert(view, image) orelse return;
    defer _ = c.XFreePixmap(view.display, source);
    const x: Span = .center(image.width, area[0]);
    const y: Span = .center(image.height, area[1]);
    _ = c.XCopyArea(view.display, source, pixmap, view.gc, x.from, y.from, @intCast(x.length), @intCast(y.length), monitor.pos.x + x.to, monitor.pos.y + y.to);
}
