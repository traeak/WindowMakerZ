//! The balloon: what an icon or a title bar has to say when the pointer rests on
//! it.

const common = @import("common.zig");
const c = common.c;
const fonts = @import("fonts.zig");
const icons = @import("icon.zig");
const paint = @import("paint.zig");
const preferences = @import("preferences.zig");
const present = @import("x11/present.zig");
const screens = @import("screen.zig");
const textures = @import("texture.zig");
const render = @import("render");
const ui = @import("ui");
const Canvas = render.Canvas;
const Color = render.Color;
const Font = render.Font;
const Image = render.Image;

/// Next to an object at that place.
pub fn wBalloonShowText(screen: *screens.Screen, window: c.Window, x: c_int, y: c_int, w: c_int, h: c_int, string: [*c]const u8) void {
    const object: render.Rect = .{ .x = x, .y = y, .w = w, .h = h };
    if (@hasDecl(c, "SHAPED_BALLOON"))
        showBubble(screen, window, object, fonts.get(screen.info_text_font), paint.textOf(string))
    else
        showBox(screen, window, object, paint.textOf(string));
}

pub fn showBubble(screen: *screens.Screen, window: c.Window, object: render.Rect, font: *Font, string: []const u8) void {
    const bubble = ui.Bubble.create(object, screen.scr_width, font, string, .top) catch return;
    defer bubble.release();
    present.setShape(window, bubble.image, 0);
    present.setBackground(screen.rcontext.?, window, bubble.image);
    showAt(window, bubble.place.x, bubble.place.y, bubble.place.w, bubble.place.h);
}

fn showBox(screen: *screens.Screen, window: c.Window, object: render.Rect, string: []const u8) void {
    const font = fonts.get(screen.info_text_font);
    const text_w, const text_h = ui.bubble.sizeOf(font, string);
    const w = text_w + 8;
    const h = text_h + 4;

    const x = if (object.x < 0) 0 else if (object.x + w > screen.scr_width - 1) screen.scr_width - w else object.x;
    const above = object.y - (h + 2);
    const y = if (above < 0) @max(0, object.y + object.h) else above;

    const image = Image.create(@intCast(w), @intCast(h), .rgb) catch return;
    defer image.release();
    image.fill(boxColor(screen));
    ui.bubble.drawText(.init(image), font, 4, 2, string, paint.colorOf(screen.window_title_color[0]));
    present.setBackground(screen.rcontext.?, window, image);
    showAt(window, x, y, w, h);
}

/// What a miniaturized window contained, and its title above that if there is one.
pub fn wBalloonShowPreview(screen: *screens.Screen, window: c.Window, object_x: c_int, object_y: c_int, title: [*c]const u8, preview: *const c.RImage) void {
    const border = icons.preview_border;
    const font = fonts.get(screen.info_text_font);
    const w: i32 = preferences.minipreview_size;
    const shortened: [*c]u8 = if (title != null) fonts.shorten(fonts.get(screen.info_text_font), title, w - border * 2) else null;
    defer if (shortened != null) common.free(shortened);
    const title_h = if (shortened != null) ui.bubble.sizeOf(font, paint.textOf(shortened))[1] + 4 else 0;
    const h = w + title_h;

    const x = if (object_x < 0) 0 else if (object_x + w > screen.scr_width - 1) screen.scr_width - w - 1 else object_x;
    const above = object_y - (h + 2);
    const y = if (above < 0) @max(0, object_y + preferences.icon_size) else above;

    const image = Image.create(@intCast(w), @intCast(h), .rgb) catch return;
    defer image.release();
    image.fill(boxColor(screen));
    const canvas: Canvas = .init(image);
    if (shortened != null)
        ui.bubble.drawText(canvas, font, border, border, paint.textOf(shortened), paint.colorOf(screen.window_title_color[0]));
    const visible = w - 1 - border * 2;
    canvas.clipped(.{ .x = border, .y = border + title_h, .w = visible, .h = visible })
        .copy(@ptrCast(preview), border, border + title_h);

    present.setShape(window, null, 0);
    present.setBackground(screen.rcontext.?, window, image);
    showAt(window, x, y, w, h);
}

fn boxColor(screen: *const screens.Screen) Color {
    const texture: *const textures.Texture = screen.window_title_texture[0] orelse return paint.gray(screen);
    return paint.colorOf(texture.any.color);
}

fn showAt(window: c.Window, x: i32, y: i32, w: i32, h: i32) void {
    present.wShowPopup(window, x, y, w, h);
}
