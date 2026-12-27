//! Textures: how they are described in property lists, and how they look.

const std = @import("std");
const common = @import("common.zig");
const settings = @import("settings.zig");
const render = @import("render");
const c = common.c;
const tr = common.tr;
const eql = std.ascii.eqlIgnoreCase;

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

pub fn colorOf(color: render.Color) c.RColor {
    return .{ .red = color.red, .green = color.green, .blue = color.blue, .alpha = 255 };
}

/// Null if the server does not know the name.
pub fn parseColor(context: *c.RContext, name: [*:0]const u8) ?render.Color {
    var color = std.mem.zeroes(c.XColor);
    if (c.XParseColor(context.dpy, context.cmap, name, &color) == 0) return null;
    return .{ .red = @truncate(color.red >> 8), .green = @truncate(color.green >> 8), .blue = @truncate(color.blue >> 8), .alpha = 255 };
}

/// In the way the settings have it.
pub fn describeColor(buffer: *[8]u8, color: render.Color) [:0]const u8 {
    return std.fmt.bufPrintSentinel(buffer, "#{x:0>2}{x:0>2}{x:0>2}", .{ color.red, color.green, color.blue }, 0) catch unreachable;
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

// Descriptions

/// The end of the name of a kind, after the letters that say more.
fn endsWith(kind: []const u8, letters: usize, end: []const u8) bool {
    return kind.len > letters and eql(kind[letters..], end);
}

fn isTextured(kind: []const u8) bool {
    return endsWith(kind, 2, "gradient") and std.ascii.toLower(kind[0]) == 't';
}

/// Whether everything is there that is necessary to draw it.
pub fn isComplete(texture: ?*c.WMPropList) bool {
    const array = texture orelse return false;
    if (c.WMIsPLArray(array) == 0) return false;
    const count: usize = @intCast(c.WMGetPropListItemCount(array));
    for (0..count) |i| if (textAt(array, i) == null) return false;
    if (count == 0) return false;
    const kind = textAt(array, 0).?;
    if (eql(kind, "solid")) return count >= 2;
    if (eql(kind, "igradient")) return count >= 7;
    if (endsWith(kind, 1, "gradient")) return count >= 3;
    if (endsWith(kind, 2, "gradient")) return switch (std.ascii.toLower(kind[0])) {
        't' => count >= 5,
        'm' => count >= 3,
        else => false,
    };
    return endsWith(kind, 1, "pixmap") and std.mem.findScalar(u8, "tcfsm", std.ascii.toLower(kind[0])) != null and count >= 3;
}

pub fn isPixmap(texture: *c.WMPropList) bool {
    return endsWith(textAt(texture, 0).?, 1, "pixmap");
}

pub fn warnAbout(texture: *c.WMPropList) void {
    const text = c.WMGetPropListDescription(texture, c.False);
    defer c.wfree(text);
    common.warning(@src(), tr("error creating texture %s"), .{text});
}

// Drawing them

pub const Edge = enum {
    none,
    raised,
    /// With a dark line at the bottom and at the right.
    icon,
    resizebar,
    /// Around the four items of a menu.
    menu,
};

/// It has to be complete. The file gets a copy without the edge.
pub fn draw(context: *c.RContext, texture: *c.WMPropList, w: i32, h: i32, edge: Edge, file: ?[:0]const u8) *render.Image {
    const image = drawPlain(context, texture, w, h);
    if (file) |path| save(path, @ptrCast(image));
    const target: *c.RImage = @ptrCast(image);
    switch (edge) {
        .none => {},
        .raised => c.RBevelImage(target, c.RBEV_RAISED2),
        .icon => c.RBevelImage(target, c.RBEV_RAISED3),
        .resizebar => drawResizebarEdge(target),
        .menu => {
            drawItemEdges(target);
            c.RBevelImage(target, c.RBEV_RAISED2);
        },
    }
    return withoutAlpha(image);
}

fn drawPlain(context: *c.RContext, texture: *c.WMPropList, w: i32, h: i32) *render.Image {
    const kind = textAt(texture, 0).?;
    const width: c_uint = @intCast(w);
    const height: c_uint = @intCast(h);
    if (isPixmap(texture)) {
        const source = load(context, kind, textAt(texture, 1).?) orelse return drawSolid(w, h, black);
        defer c.RReleaseImage(source);
        return made(switch (std.ascii.toLower(kind[0])) {
            't' => c.RMakeTiledImage(source, width, height),
            'c' => c.RMakeCenteredImage(source, width, height, &colorAt(context, texture, 2)),
            else => c.RScaleImage(source, width, height),
        });
    }
    if (isTextured(kind)) {
        const source = load(context, kind, textAt(texture, 1).?) orelse return drawSolid(w, h, black);
        defer c.RReleaseImage(source);
        const above = gradient(w, h, colorAt(context, texture, 3), colorAt(context, texture, 4), directionOf(kind, 1));
        defer above.release();
        const image = made(c.RMakeTiledImage(source, width, height));
        combine(image, above, c.atoi(textAt(texture, 2).?));
        return image;
    }
    if (eql(kind, "solid")) return drawSolid(w, h, colorAt(context, texture, 1));
    if (eql(kind, "igradient")) {
        var first = [_]c.RColor{ colorAt(context, texture, 1), colorAt(context, texture, 2) };
        var second = [_]c.RColor{ colorAt(context, texture, 4), colorAt(context, texture, 5) };
        const widths = [_]c_int{ c.atoi(textAt(texture, 3).?), c.atoi(textAt(texture, 6).?) };
        return made(c.RRenderInterwovenGradient(width, height, &first, widths[0], &second, widths[1]));
    }
    if (endsWith(kind, 1, "gradient")) return gradient(w, h, colorAt(context, texture, 1), colorAt(context, texture, 2), directionOf(kind, 0));

    const colors = common.gpa.alloc(c.RColor, @intCast(c.WMGetPropListItemCount(texture) - 2)) catch common.oom();
    defer common.gpa.free(colors);
    for (colors, 2..) |*color, i| color.* = colorAt(context, texture, i);
    return multiGradient(w, h, colors, directionOf(kind, 1));
}

const black: c.RColor = .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 };

fn drawSolid(w: i32, h: i32, color: c.RColor) *render.Image {
    const image = made(c.RCreateImage(@intCast(w), @intCast(h), c.False));
    c.RClearImage(@ptrCast(image), &color);
    return image;
}

/// White if there is no color with this name.
fn colorAt(context: *c.RContext, texture: *c.WMPropList, index: usize) c.RColor {
    var color: c.XColor = undefined;
    if (c.XParseColor(context.dpy, context.cmap, textAt(texture, index).?, &color) == 0) return .{ .red = 255, .green = 255, .blue = 255, .alpha = 255 };
    return .{ .red = @truncate(color.red >> 8), .green = @truncate(color.green >> 8), .blue = @truncate(color.blue >> 8), .alpha = 255 };
}

fn directionOf(kind: [:0]const u8, letter: usize) Direction {
    return Direction.of(kind[letter]) orelse {
        common.warning(@src(), tr("unknown direction in '%s', falling back to diagonal"), .{kind.ptr});
        return .diagonal;
    };
}

/// An image of the user.
fn load(context: *c.RContext, kind: [:0]const u8, name: [:0]const u8) ?*c.RImage {
    const path = c.wfindfileinarray(settings.object("PixmapPath"), name);
    if (path == null) {
        common.warning(@src(), tr("could not find file '%s' for texture type %s"), .{ name.ptr, kind.ptr });
        return null;
    }
    defer c.wfree(path);
    return c.RLoadImage(context, path, 0) orelse {
        common.warning(@src(), tr("could not load file '%s': %s"), .{ path, c.RMessageForError(c.RErrorCode) });
        return null;
    };
}

fn gray(value: u8, alpha: u8) c.RColor {
    return .{ .red = value, .green = value, .blue = value, .alpha = alpha };
}

fn drawResizebarEdge(image: *c.RImage) void {
    const light = gray(80, 0);
    const dark = gray(40, 0);
    const right = image.width - 1;
    const bottom = image.height - 1;
    const corner = 28;
    c.ROperateLine(image, c.RSubtractOperation, 0, 0, right, 0, &dark);
    c.ROperateLine(image, c.RAddOperation, 0, 1, right, 1, &light);
    for ([_]c_int{ corner, right - corner - 1 }) |x| {
        c.ROperateLine(image, c.RSubtractOperation, x, 2, x, bottom, &dark);
        c.ROperateLine(image, c.RAddOperation, x + 1, 2, x + 1, bottom, &light);
    }
}

fn drawItemEdges(image: *c.RImage) void {
    const right = image.width - 1;
    const h = @divTrunc(image.height, 4);
    for (1..4) |i| {
        const y = @as(c_int, @intCast(i)) * h;
        c.ROperateLine(image, c.RSubtractOperation, 0, y - 2, right, y - 2, &gray(40, 0));
        c.RDrawLine(image, 0, y - 1, right, y - 1, &gray(0, 255));
        c.ROperateLine(image, c.RAddOperation, 1, y, right - 1, y, &gray(80, 0));
    }
}

/// Transparent parts keep their color. Releases the one it gets.
fn withoutAlpha(image: *render.Image) *render.Image {
    if (image.format != .rgba) return image;
    defer image.release();
    const result = render.Image.create(image.w(), image.h(), .rgb) catch common.oom();
    for (0..image.h()) |y| for (0..image.w()) |x| {
        @memcpy(result.pixel(x, y)[0..3], image.pixel(x, y)[0..3]);
    };
    return result;
}

// Small copies in files, so that WPrefs does not have to draw them when it starts

fn save(path: [:0]const u8, image: *c.RImage) void {
    const channels: c_uint = if (image.format == c.RRGBAFormat) 4 else 3;
    const file = c.fopen(path, "wb") orelse return common.failure(@src(), "%s", .{path.ptr});
    _ = c.fprintf(file, "%02x%02x%1x", image.width, image.height, channels);
    _ = c.fwrite(image.data, 1, @as(usize, @intCast(image.width * image.height)) * channels, file);
    _ = c.fsync(c.fileno(file));
    if (c.fclose(file) < 0) common.failure(@src(), "%s", .{path.ptr});
}

/// Null if there is none, or not all of it.
pub fn restore(path: [:0]const u8) ?*render.Image {
    const file = c.fopen(path, "rb") orelse return null;
    defer _ = c.fclose(file);
    var w: c_uint = 0;
    var h: c_uint = 0;
    var channels: c_uint = 0;
    if (c.fscanf(file, "%02x%02x%1x", &w, &h, &channels) != 3) {
        common.warning(@src(), tr("could not read size of image from '%s', ignoring"), .{path.ptr});
        return null;
    }
    if (channels < 3 or channels > 4) {
        common.warning(@src(), tr("image \"%s\" has an invalid depth of %d, ignoring"), .{ path.ptr, channels });
        return null;
    }
    if (w == 0 or h == 0) return null;
    const image: *c.RImage = c.RCreateImage(w, h, @intFromBool(channels == 4)) orelse {
        common.warning(@src(), tr("could not create RImage for \"%s\": %s"), .{ path.ptr, c.RMessageForError(c.RErrorCode) });
        return null;
    };
    const size = @as(usize, w) * h * channels;
    if (c.fread(image.data, 1, size, file) != size) {
        c.RReleaseImage(image);
        return null;
    }
    return withoutAlpha(@ptrCast(image));
}
