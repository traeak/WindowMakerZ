//! The picture that shows how windows, menus and icons look with the textures and colors.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const render = @import("render");
const textures = @import("textures.zig");
const ui = @import("ui");
const c = common.c;
const tr = common.tr;
const Image = render.Image;
const Canvas = render.Canvas;
const Rect = render.Rect;

/// What has a texture.
pub const Part = enum {
    focused,
    unfocused,
    owner,
    resizebar,
    menu_title,
    menu_items,
    icon,
    background,

    pub fn place(part: Part) Rect {
        return switch (part) {
            .focused => .{ .x = 30, .y = 10, .w = 190, .h = 20 },
            .unfocused => .{ .x = 30, .y = 40, .w = 190, .h = 20 },
            .owner => .{ .x = 30, .y = 70, .w = 190, .h = 20 },
            .resizebar => .{ .x = 30, .y = 100, .w = 190, .h = 9 },
            .menu_title => .{ .x = 30, .y = 120, .w = 90, .h = 20 },
            .menu_items => .{ .x = 30, .y = 140, .w = 90, .h = 4 * item_h },
            .icon => .{ .x = 155, .y = 130, .w = 64, .h = 64 },
            .background => .{ .x = 0, .y = 0, .w = w, .h = h },
        };
    }

    pub fn hand(part: Part) ?Point {
        return switch (part) {
            .menu_items => .{ .x = 5, .y = 160 },
            .icon => .{ .x = 130, .y = 150 },
            .background => null,
            else => .{ .x = 5, .y = part.place().y },
        };
    }
};

/// What has a color.
pub const Colored = enum {
    focused_title,
    unfocused_title,
    owner_title,
    menu_title,
    item,
    disabled_item,
    highlight,
    highlighted_item,
    focused_border,
    border,
    selected_border,
    icon_title,
    icon_title_back,
    clip_title,
    collapsed_clip_title,

    /// Null if there is nothing to click on.
    pub fn place(colored: Colored) ?Rect {
        return switch (colored) {
            .focused_title => Part.focused.place(),
            .unfocused_title => Part.unfocused.place(),
            .owner_title => Part.owner.place(),
            .menu_title => Part.menu_title.place(),
            .item, .disabled_item, .highlight, .highlighted_item => itemPlace(@as(i32, @backingInt(colored)) - @backingInt(Colored.item)),
            .focused_border, .border, .selected_border => null,
            .icon_title, .icon_title_back, .clip_title, .collapsed_clip_title => Part.icon.place(),
        };
    }

    pub fn hand(colored: Colored) ?Point {
        return switch (colored) {
            .highlighted_item => Colored.highlight.hand(),
            .icon_title, .icon_title_back, .clip_title, .collapsed_clip_title => .{ .x = 130, .y = 132 },
            else => .{ .x = 5, .y = (colored.place() orelse return null).y },
        };
    }
};

pub const Point = struct { x: i32, y: i32 };
pub const Parts = std.EnumSet(Part);
pub const ColoredSet = std.EnumSet(Colored);

pub const MenuStyle = enum { normal, single_texture, flat };

pub const w = 236;
pub const h = 211;
const item_h = 20;
/// Of the icon.
const icon_size = 64;
/// How much the corners of the clip cover.
const corner = 23;

fn itemPlace(number: i32) Rect {
    const items = Part.menu_items.place();
    return .{ .x = items.x, .y = items.y + number * item_h, .w = items.w, .h = item_h };
}

pub const Preview = struct {
    host: *host_zig.Host,
    /// What is visible.
    image: *Image,
    /// Without texts and the hand.
    plain: *Image,
    /// Only the background.
    back: *Image,
    hand: *Image,
    /// Those of the section, which have to be complete.
    textures: std.enums.EnumArray(Part, *c.WMPropList) = .initUndefined(),
    colors: std.enums.EnumArray(Colored, *c.WMColor) = .initUndefined(),
    menu_style: MenuStyle = .normal,
    alignment: ui.Align = .center,

    pub fn init(host: *host_zig.Host) error{OutOfMemory}!Preview {
        return .{
            .host = host,
            .image = try Image.create(w, h, .rgb),
            .plain = try Image.create(w, h, .rgb),
            .back = try Image.create(w, h, .rgb),
            .hand = host.imageOf(&hand_xpm),
        };
    }

    // The hand

    pub fn drawHand(preview: *Preview, place: ?Point) void {
        const at = place orelse return;
        Canvas.init(preview.image).draw(preview.hand, at.x, at.y);
    }

    pub fn removeHand(preview: *Preview, place: ?Point) void {
        const at = place orelse return;
        Canvas.init(preview.image).clipped(.{ .x = at.x, .y = at.y, .w = 22, .h = 22 }).copy(preview.back, 0, 0);
    }

    // The textures

    /// With the colors that are on them. The background needs all others too.
    pub fn drawParts(preview: *Preview, parts: Parts) void {
        if (parts.contains(.background)) {
            const image = preview.drawTexture(.background, w, h, .none);
            defer image.release();
            for ([_]*Image{ preview.image, preview.plain, preview.back }) |target| Canvas.init(target).copy(image, 0, 0);
        }
        var colored: ColoredSet = .empty;
        var each = parts.iterator();
        while (each.next()) |part| switch (part) {
            .focused => {
                preview.drawPart(part, .raised);
                colored.setUnion(.initMany(&.{ .focused_title, .focused_border }));
            },
            .unfocused, .owner, .menu_title => {
                preview.drawPart(part, .raised);
                colored.insert(switch (part) {
                    .unfocused => .unfocused_title,
                    .owner => .owner_title,
                    else => .menu_title,
                });
                colored.insert(.border);
            },
            .resizebar => {
                preview.drawPart(part, .resizebar);
                colored.insert(.border);
            },
            .menu_items => {
                preview.drawMenu();
                colored.setUnion(.initMany(&.{ .item, .disabled_item, .highlight, .highlighted_item, .border }));
            },
            .icon => preview.drawPart(part, preview.iconEdge()),
            .background => {},
        };
        preview.drawColored(colored);
    }

    fn drawTexture(preview: *Preview, part: Part, width: i32, height: i32, edge: textures.Edge) *Image {
        return textures.draw(preview.host.context, preview.textures.get(part), width, height, edge, null);
    }

    fn drawPart(preview: *Preview, part: Part, edge: textures.Edge) void {
        const place = part.place();
        const image = preview.drawTexture(part, place.w, place.h, edge);
        defer image.release();
        for (preview.both()) |canvas| canvas.copy(image, place.x, place.y);
    }

    fn iconEdge(preview: *Preview) textures.Edge {
        return if (textures.isPixmap(preview.textures.get(.icon))) .none else .icon;
    }

    fn drawMenu(preview: *Preview) void {
        switch (preview.menu_style) {
            .normal => {
                const place = Part.menu_items.place();
                const image = preview.drawTexture(.menu_items, place.w, item_h, .raised);
                defer image.release();
                for (0..4) |i| for (preview.both()) |canvas| canvas.copy(image, place.x, itemPlace(@intCast(i)).y);
            },
            .single_texture => preview.drawPart(.menu_items, .menu),
            .flat => preview.drawPart(.menu_items, .raised),
        }
    }

    // The colors

    fn both(preview: *Preview) [2]Canvas {
        return .{ .init(preview.image), .init(preview.plain) };
    }

    fn color(preview: *const Preview, which: Colored) render.Color {
        const rgb = textures.colorOf(preview.colors.get(which));
        return .{ .red = rgb.red, .green = rgb.green, .blue = rgb.blue, .alpha = 255 };
    }

    pub fn drawColored(preview: *Preview, wanted: ColoredSet) void {
        const host = preview.host;
        const bold = host.boldFontOfSize(12);
        const font = host.fontOfSize(12);
        const canvas: Canvas = .init(preview.image);
        if (wanted.contains(.focused_title)) preview.redrawText(.focused_title, bold, .focused_title, preview.alignment, tr("Focused Window"));
        if (wanted.contains(.unfocused_title)) preview.redrawText(.unfocused_title, bold, .unfocused_title, preview.alignment, tr("Unfocused Window"));
        if (wanted.contains(.owner_title)) preview.redrawText(.owner_title, bold, .owner_title, preview.alignment, tr("Owner of Focused Window"));
        if (wanted.contains(.menu_title)) preview.redrawText(.menu_title, bold, .menu_title, .left, tr("Menu Title"));
        if (wanted.contains(.item)) {
            preview.redrawText(.item, font, .item, .left, tr("Normal Item"));
            // The last one
            preview.redrawText(.highlighted_item, font, .item, .left, tr("Normal Item"));
        }
        if (wanted.contains(.disabled_item)) preview.redrawText(.disabled_item, font, .disabled_item, .left, tr("Disabled Item"));
        if (wanted.contains(.highlight)) {
            const place = Colored.highlight.place().?;
            for (preview.both()) |target| target.fill(.{ .x = place.x + 1, .y = place.y + 1, .w = place.w - 3, .h = place.h - 3 }, preview.color(.highlight));
        }
        if (wanted.contains(.highlight) or wanted.contains(.highlighted_item))
            preview.redrawText(.highlight, font, .highlighted_item, .left, tr("Highlighted"));
        if (wanted.contains(.border)) preview.drawBorders();
        if (wanted.contains(.focused_border)) for (preview.both()) |target| drawOutline(target, Part.focused.place(), preview.color(.focused_border));
        if (wanted.contains(.icon_title) or wanted.contains(.icon_title_back)) preview.drawIconTitle();
        if (wanted.contains(.clip_title) or wanted.contains(.collapsed_clip_title)) preview.drawClip();

        const icon = Part.icon.place();
        const clip: Rect = .{ .x = icon.x + corner, .y = icon.y + icon_size - 18, .w = 22, .h = 15 };
        if (wanted.contains(.clip_title)) drawText(canvas, bold, clip, .left, tr("Clip"), preview.color(.clip_title));
        if (wanted.contains(.collapsed_clip_title)) {
            drawText(canvas, bold, .{ .x = icon.x + 2, .y = icon.y + 2, .w = 26, .h = 15 }, .left, tr("Coll."), preview.color(.collapsed_clip_title));
            drawText(canvas, bold, clip, .left, tr("Clip"), preview.color(.collapsed_clip_title));
        }
    }

    /// Instead of what is at this place.
    fn redrawText(preview: *Preview, at: Colored, font: *render.Font, which: Colored, alignment: ui.Align, text: []const u8) void {
        const canvas: Canvas = .init(preview.image);
        const place = at.place().?;
        canvas.clipped(place).copy(preview.plain, 0, 0);
        drawText(canvas, font, place, alignment, text, preview.color(which));
    }

    fn drawText(canvas: Canvas, font: *render.Font, place: Rect, alignment: ui.Align, text: []const u8, ink: render.Color) void {
        const x = place.x + switch (alignment) {
            .left => 5,
            .center => @divTrunc(place.w - font.width(text), 2),
            .right => place.w - 5 - font.width(text),
        };
        canvas.text(font, x, place.y + @divTrunc(place.h - font.height, 2), text, ink);
    }

    /// Around a title bar. The window covers a part of the right and lower lines.
    fn drawOutline(canvas: Canvas, place: Rect, ink: render.Color) void {
        const left = place.x - 1;
        const top = place.y - 1;
        const right = left + place.w;
        const bottom = top + place.h;
        canvas.line(left, top, right, top, ink);
        canvas.line(left, bottom, right, bottom, ink);
        canvas.line(left, top, left, bottom, ink);
        canvas.line(right, top, right, bottom, ink);
    }

    fn drawBorders(preview: *Preview) void {
        const ink = preview.color(.border);
        for (preview.both()) |canvas| {
            drawOutline(canvas, Part.unfocused.place(), ink);
            drawOutline(canvas, Part.owner.place(), ink);
            // The resizebar
            canvas.line(30, 100, 30, 109, ink);
            canvas.line(31, 109, 219, 109, ink);
            canvas.line(220, 100, 220, 109, ink);
            // The menu
            canvas.line(29, 120, 29, 220, ink);
            canvas.line(29, 119, 119, 119, ink);
            canvas.line(119, 120, 119, 220, ink);
        }
    }

    fn drawIconTitle(preview: *Preview) void {
        preview.drawPart(.icon, preview.iconEdge());
        const rgb = textures.colorOf(preview.colors.get(.icon_title_back));
        var hsv: c.RHSVColor = undefined;
        c.RRGBtoHSV(&rgb, &hsv);
        const value: c_int = hsv.value;
        const light = withValue(hsv, @min(255, @divTrunc(value * 16, 10)));
        const dim = withValue(hsv, @divTrunc(value, 2));

        const canvas: Canvas = .init(preview.image);
        const icon = Part.icon.place();
        const right = icon.x + icon.w - 1;
        const bottom = icon.y + 12;
        canvas.fill(.{ .x = icon.x + 1, .y = icon.y + 1, .w = icon.w - 2, .h = 11 }, preview.color(.icon_title_back));
        canvas.line(icon.x, icon.y, icon.x, bottom, light);
        canvas.line(icon.x + 1, icon.y, right - 1, icon.y, light);
        canvas.line(right, icon.y, right, bottom, dim);
        const place: Rect = .{ .x = icon.x, .y = icon.y, .w = icon.w, .h = 13 };
        drawText(canvas, preview.host.fontOfSize(10), place, .left, tr("Icon Text"), preview.color(.icon_title));
    }

    fn withValue(hsv: c.RHSVColor, value: c_int) render.Color {
        var other = hsv;
        other.value = @intCast(value);
        var rgb: c.RColor = undefined;
        c.RHSVtoRGB(&other, &rgb);
        return .{ .red = rgb.red, .green = rgb.green, .blue = rgb.blue, .alpha = 255 };
    }

    fn drawClip(preview: *Preview) void {
        const image = preview.drawTexture(.icon, icon_size, icon_size, preview.iconEdge());
        defer image.release();
        drawCorners(@ptrCast(image));
        const canvas: Canvas = .init(preview.image);
        const icon = Part.icon.place();
        canvas.copy(image, icon.x, icon.y);

        const ink = preview.color(.clip_title);
        for (0..arrow_size) |i| {
            const n: i32 = @intCast(i);
            canvas.fill(.{ .x = icon.x + icon_size - 5 - arrow_size + n, .y = icon.y + 5 + n, .w = arrow_size - n, .h = 1 }, ink);
            canvas.fill(.{ .x = icon.x + 5, .y = icon.y + icon_size - 5 - arrow_size + n, .w = n + 1, .h = 1 }, ink);
        }
    }

    const arrow_size = 8;

    /// The two buttons of the clip.
    fn drawCorners(tile: *c.RImage) void {
        const end = icon_size - 1;
        const black: c.RColor = .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 };
        const dark: c.RColor = .{ .red = 60, .green = 60, .blue = 60, .alpha = 0 };
        const light: c.RColor = .{ .red = 80, .green = 80, .blue = 80, .alpha = 0 };
        const add = c.RAddOperation;
        const subtract = c.RSubtractOperation;
        const arrow = corner - 15;

        c.ROperateLine(tile, subtract, end - corner, 0, end - 1, corner - 1, &dark);
        c.RDrawLine(tile, end - corner - 1, 0, end, corner + 1, &black);
        c.ROperateLine(tile, add, end - corner, 2, end - 2, corner, &light);
        // Around its arrow
        c.ROperateLine(tile, subtract, end - 6 - arrow, 4, end - 4, 4, &dark);
        c.ROperateLine(tile, subtract, end - 5 - arrow, 5, end - 4, 6 + arrow, &dark);
        c.ROperateLine(tile, add, end - 4, 4, end - 4, 6 + arrow, &light);

        c.ROperateLine(tile, add, 2, end - corner + 2, corner - 2, end - 2, &dark);
        c.RDrawLine(tile, 0, end - corner - 1, corner + 1, end, &black);
        c.ROperateLine(tile, subtract, 0, end - corner - 2, corner + 1, end - 1, &light);
        c.ROperateLine(tile, subtract, 4, end - 6 - arrow, 4, end - 4, &dark);
        c.ROperateLine(tile, subtract, 5, end - 5 - arrow, 6 + arrow, end - 4, &dark);
        c.ROperateLine(tile, add, 4, end - 4, 6 + arrow, end - 4, &light);
    }
};

const hand_xpm = [_][*:0]const u8{
    "22 21 19 1",
    "       c None",
    ".      c #030305",
    "+      c #7F7F7E",
    "@      c #B5B5B6",
    "#      c #C5C5C6",
    "$      c #969697",
    "%      c #FDFDFB",
    "&      c #F2F2F4",
    "*      c #E5E5E4",
    "=      c #ECECEC",
    "-      c #DCDCDC",
    ";      c #D2D2D0",
    ">      c #101010",
    ",      c #767674",
    "'      c #676767",
    ")      c #535355",
    "!      c #323234",
    "~      c #3E3C56",
    "{      c #333147",
    "                      ",
    "       .....          ",
    "     ..+@##$.         ",
    "    .%%%&@..........  ",
    "   .%*%%&#%%%%%%%%%$. ",
    "  .*#%%%%%%%%%&&&&==. ",
    " .-%%%%%%%%%=*-;;;#$. ",
    " .-%%%%%%%%&..>.....  ",
    " >-%%%%%%%%%*#+.      ",
    " >-%%%%%%%%%*@,.      ",
    " >#%%%%%%%%%*@'.      ",
    " >$&&%%%%%%=...       ",
    " .+@@;=&%%&;$,>       ",
    "  .',$@####$+).       ",
    "   .!',+$++,'.        ",
    "     ..>>>>>.         ",
    "                      ",
    "     ~~{{{~~          ",
    "   {{{{{{{{{{{        ",
    "     ~~{{{~~          ",
    "                      ",
};
