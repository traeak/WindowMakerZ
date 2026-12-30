//! What a menu looks like. The rest of the menus is in menu.zig.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const fonts = @import("fonts.zig");
const framewin = @import("framewin.zig");
const menus = @import("menu.zig");
const Picture = @import("x11/present.zig").Picture;
const render = @import("render");
const paint = @import("paint.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const textures = @import("texture.zig");
const colorOf = paint.colorOf;

const textOf = paint.textOf;
const Canvas = render.Canvas;
const Color = render.Color;
const Image = render.Image;

/// Exists as long as the menu is on the screen.
pub const Surface = struct {
    /// Without the entries.
    background: *Image,
    image: *Image,
    picture: Picture,

    fn of(menu: *menus.Menu) ?*Surface {
        return @ptrCast(@alignCast(menu.surface));
    }
};

fn entriesOf(menu: *const menus.Menu) []const *menus.Entry {
    if (menu.entries == null) return &.{};
    return @as([*]const *menus.Entry, @ptrCast(menu.entries))[0..cast(usize, menu.entry_no)];
}

/// Finds out how large the menu has to be.
pub fn wMenuRealize(menu: *menus.Menu) void {
    realize(menu.brother);
    realize(menu);
}

fn realize(menu: *menus.Menu) void {
    const screen: *screens.Screen = menu.frame.*.screen_ptr;
    const frame = menu.frame;

    var flags: c_int = framewin.features.border;
    if (menu.flags.titled) flags |= framewin.features.titlebar | framewin.features.right_button;
    framewin.wFrameWindowUpdateBorders(frame, flags);

    var title_width: i32 = 0;
    var title_height: i32 = 0;
    if (menu.flags.titled) {
        title_height = frame.*.top_width;
        title_width = fonts.get(screen.menu_title_font).width(textOf(frame.*.title)) + title_height +
            @as(i32, if (preferences.new_style == preferences.titlebars.new) 16 else 8);
    }

    const font = fonts.get(screen.menu_entry_font);
    const entry_height = font.height + 6 + preferences.menu_text_clearance * 2;
    var left: i32 = 0;
    var right: i32 = 0;
    for (entriesOf(menu)) |entry| {
        var width = font.width(textOf(entry.text)) + 10;
        if (iconOf(entry)) |icon| width += icon.width + 4;
        if (entry.flags.indicator) width += c.MENU_INDICATOR_SPACE;
        left = @max(left, width);
        right = @max(right, if (entry.rtext != null)
            font.width(textOf(entry.rtext)) + 10
        else
            @as(i32, if (entry.cascade >= 0) 16 else 4));
    }
    const width = @max(left + right, title_width);
    const height = menu.entry_no * entry_height - 1;

    menu.entry_height = cast(c_short, entry_height);
    cores.wCoreConfigure(menu.menu, 0, title_height, width, height);
    framewin.wFrameWindowResize(frame, width, height + frame.*.top_width + frame.*.bottom_width);
    menu.flags.realized = true;
    wMenuPaint(menu);
}

/// Paints all of the menu, if it is on the screen.
pub fn wMenuPaint(menu: *menus.Menu) void {
    if (!menu.flags.mapped or !menu.flags.realized) return;
    const width = menu.menu.*.width;
    const height = menu.menu.*.height;
    wMenuReleaseSurface(menu);
    if (width < 1 or height < 1) return;

    const background = renderBackground(menu, width, height) orelse return;
    const image = background.clone() catch common.oom();
    for (0..entriesOf(menu).len) |i| drawEntry(menu, image, i, i == menu.selected_entry);
    const picture = Picture.show(menu.menu.*.screen_ptr.*.rcontext.?, menu.menu.*.window, image) orelse {
        background.release();
        image.release();
        return;
    };
    const surface = gpa.create(Surface) catch common.oom();
    surface.* = .{ .background = background, .image = image, .picture = picture };
    menu.surface = @ptrCast(surface);
}

/// For a menu that leaves the screen.
pub fn wMenuReleaseSurface(menu: *menus.Menu) void {
    const surface = Surface.of(menu) orelse return;
    surface.picture.release();
    surface.background.release();
    surface.image.release();
    gpa.destroy(surface);
    menu.surface = null;
}

/// Paints one entry again. Does nothing if the menu is not on the screen.
pub fn wMenuPaintEntry(menu: *menus.Menu, index: c_int, selected: c_int) void {
    const surface = Surface.of(menu) orelse return;
    if (!menu.flags.realized or index < 0 or index >= menu.entry_no) return;
    const area = entryArea(menu, cast(usize, index));
    Canvas.init(surface.image).clipped(area).draw(surface.background, 0, 0);
    drawEntry(menu, surface.image, cast(usize, index), selected != 0);
    surface.picture.update(surface.image, area);
}

fn entryArea(menu: *const menus.Menu, index: usize) render.Rect {
    return .{ .x = 0, .y = cast(i32, index) * menu.entry_height, .w = menu.menu.*.width, .h = menu.entry_height };
}

fn renderBackground(menu: *menus.Menu, width: i32, height: i32) ?*Image {
    const texture = menu.menu.*.screen_ptr.*.menu_item_texture;
    const image = Image.create(cast(usize, width), cast(usize, height), .rgb) catch {
        common.warning(@src(), common.tr("could not allocate image buffer"), .{});
        return null;
    };
    const canvas = Canvas.init(image);
    image.fill(colorOf(texture.*.any.color));
    if (texture.*.any.type == textures.kinds.solid) return image;

    // Each entry has its own bevel, or there is one around all of them
    const each = preferences.menu_style == preferences.menus.normal;
    const part: *Image = @ptrCast(textures.wTextureRenderImage(texture, width, if (each) menu.entry_height else height + 1, textures.reliefs.menu_entry) orelse return image);
    defer part.release();
    // The alpha channel means nothing here: a bevel changes it
    if (each) {
        for (0..entriesOf(menu).len) |i| canvas.copy(part, 0, entryArea(menu, i).y);
        return image;
    }
    canvas.copy(part, 0, 0);
    if (preferences.menu_style == preferences.menus.single_texture) {
        for (1..@max(1, entriesOf(menu).len)) |i| {
            const y = entryArea(menu, i).y;
            image.line(.subtract, 0, y - 2, width - 1, y - 2, .{ .red = 40, .green = 40, .blue = 40, .alpha = 0 });
            image.line(.normal, 0, y - 1, width - 1, y - 1, .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 });
            image.line(.add, 0, y, width - 1, y, .{ .red = 80, .green = 80, .blue = 80, .alpha = 0 });
        }
    }
    return image;
}

fn drawEntry(menu: *menus.Menu, image: *Image, index: usize, selected: bool) void {
    const screen: *screens.Screen = menu.menu.*.screen_ptr;
    const entry = entriesOf(menu)[index];
    const area = entryArea(menu, index);
    const canvas = Canvas.init(image).clipped(area);
    const relief = screen.menu_item_auxtexture;
    const y = area.y;
    const w = area.w;
    const h = area.h;

    if (selected) canvas.fill(.{ .x = 1, .y = y + 1, .w = w - 2, .h = h - 3 }, colorOf(screen.select_color));
    if (screen.menu_item_texture.*.any.type == textures.kinds.solid) drawFrame(canvas, relief, area, edgesOf(menu, index));

    const color = colorOf(if (!entry.flags.enabled)
        screen.dtext_color
    else if (selected)
        screen.select_text_color
    else
        screen.mtext_color);
    const font = fonts.get(screen.menu_entry_font);
    const text_y = y + 3 + preferences.menu_text_clearance;
    var x: i32 = 5;
    if (entry.flags.indicator) x += c.MENU_INDICATOR_SPACE + 2;
    if (iconOf(entry)) |icon| {
        canvas.draw(icon, x, y + @divTrunc(h - icon.height, 2));
        x += icon.width + 4;
    }
    canvas.text(font, x, text_y, textOf(entry.text), color);

    if (entry.cascade >= 0) {
        const middle = y + @divTrunc(h, 2) - 1;
        canvas.line(w - 11, y + 6, w - 6, middle, colorOf(relief.*.dim));
        canvas.line(w - 11, y + h - 8, w - 6, middle, colorOf(relief.*.light));
        canvas.line(w - 12, y + 6, w - 12, y + h - 8, colorOf(relief.*.dark));
    } else if (entry.rtext != null) {
        const text = textOf(entry.rtext);
        canvas.text(font, w - 6 - font.width(text), text_y, text, color);
    }

    if (entry.flags.indicator and entry.flags.indicator_on) {
        if (indicatorOf(screen, entry.flags.indicator_type)) |indicator|
            canvas.stencil(indicator, 5, y + @divTrunc(h - indicator.height, 2), color);
    }
}

/// Which parts of the frame an entry has besides its sides.
const Edges = struct { top: bool, bottom: bool };

fn edgesOf(menu: *const menus.Menu, index: usize) Edges {
    if (preferences.menu_style != preferences.menus.flat or menu.entry_no <= 1) return .{ .top = true, .bottom = true };
    return .{ .top = index == 0, .bottom = index == entriesOf(menu).len - 1 };
}

fn drawFrame(canvas: Canvas, relief: *const textures.Solid, area: render.Rect, edges: Edges) void {
    const right = area.w - 1;
    const top = area.y;
    const bottom = area.y + area.h - 1;
    canvas.line(right, top, right, bottom, colorOf(relief.dim));
    if (edges.bottom) canvas.line(1, bottom - 1, right, bottom - 1, colorOf(relief.dim));
    canvas.line(0, top, 0, bottom, colorOf(relief.light));
    if (edges.top) canvas.line(0, top, right, top, colorOf(relief.light));
    if (edges.bottom) canvas.line(0, bottom, right, bottom, colorOf(relief.dark));
}

fn iconOf(entry: *const menus.Entry) ?*Image {
    if (preferences.window_list_app_icons == 0 or entry.icon == null) return null;
    return @ptrCast(@alignCast(entry.icon.*.picture));
}

fn indicatorOf(screen: *const screens.Screen, kind: u8) ?*Image {
    const pixmap = switch (kind) {
        menus.signs.diamond => screen.menu_radio_indicator,
        menus.signs.check => screen.menu_check_indicator,
        menus.signs.miniwindow => screen.menu_mini_indicator,
        menus.signs.hidden => screen.menu_hide_indicator,
        menus.signs.shaded => screen.menu_shade_indicator,
        menus.signs.snap_vertically => screen.menu_snap_vertical_indicator,
        menus.signs.snap_horizontally => screen.menu_snap_horizontal_indicator,
        menus.signs.central => screen.menu_central_indicator,
        menus.signs.snap_right => screen.menu_snap_rh_indicator,
        menus.signs.snap_left => screen.menu_snap_lh_indicator,
        menus.signs.snap_top => screen.menu_snap_th_indicator,
        menus.signs.snap_bottom => screen.menu_snap_bh_indicator,
        menus.signs.snap_top_left => screen.menu_snap_tl_indicator,
        menus.signs.snap_top_right => screen.menu_snap_tr_indicator,
        menus.signs.snap_bottom_left => screen.menu_snap_bl_indicator,
        menus.signs.snap_bottom_right => screen.menu_snap_br_indicator,
        menus.signs.tiled => screen.menu_snap_tiled_indicator,
        else => return null,
    };
    if (pixmap == null) return null;
    return @ptrCast(@alignCast(pixmap.*.picture));
}
