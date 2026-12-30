//! What the frame of a window or a menu looks like: the title bar, its buttons
//! and the resize bar. The rest of the frames is in framewin.zig.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const c = common.c;
const cast = common.cast;
const fonts = @import("fonts.zig");
const framewin = @import("framewin.zig");
const paint = @import("paint.zig");
const preferences = @import("preferences.zig");
const present = @import("x11/present.zig");
const textures = @import("texture.zig");
const render = @import("render");
const Canvas = render.Canvas;
const Color = render.Color;
const Image = render.Image;

/// Paints everything that can have changed.
pub fn wFrameWindowPaint(frame: *framewin.Frame) void {
    const all = frame.flags.need_texture_remake;
    frame.flags.need_texture_remake = false;
    frame.flags.painted = true;
    if (frame.flags.is_client_window_frame) frame.flags.justification = @intCast(preferences.title_justification);

    if (frame.titlebar != null) {
        const back: Back = .of(frame);
        defer back.release();
        show(frame.titlebar, renderTitle(frame, back));
        for ([_][*c]cores.Core{ frame.left_button, languageButton(frame), frame.right_button }) |button| {
            if (button != null) show(button, renderButton(frame, button, back, false));
        }
    }
    if (all and frame.resizebar != null and frame.resizebar_texture != null and frame.resizebar_texture[0] != null)
        show(frame.resizebar, renderResizebar(frame));
}

/// Paints one of the buttons in the title bar.
pub fn wFrameWindowPaintButton(frame: *framewin.Frame, button: *cores.Core, pushed: c_int) void {
    const back: Back = if (preferences.new_style == preferences.titlebars.new) .of(frame) else .{ .texture = frame.title_texture[frame.flags.state], .image = null };
    defer back.release();
    show(button, renderButton(frame, button, back, pushed != 0));
}

fn show(window: *cores.Core, image: ?*Image) void {
    const rendered = image orelse return;
    defer rendered.release();
    present.setBackground(window.screen_ptr.*.rcontext.?, window.window, rendered);
}

fn blank(width: c_int, height: c_int, color: Color) ?*Image {
    const image = Image.create(cast(usize, @max(1, width)), cast(usize, @max(1, height)), .rgb) catch {
        common.warning(@src(), common.tr("could not allocate image buffer"), .{});
        return null;
    };
    image.fill(color);
    return image;
}

/// What is behind the title. In the new style the buttons are pieces of it.
const Back = struct {
    texture: *textures.Texture,
    /// All of it, without edges. Null for a solid color.
    image: ?*Image,

    fn of(frame: *const framewin.Frame) Back {
        const texture: *textures.Texture = frame.title_texture[frame.flags.state];
        return .{
            .texture = texture,
            .image = if (texture.any.type == textures.kinds.solid)
                null
            else
                @ptrCast(textures.wTextureRenderImage(texture, frame.core.*.width + 1, frame.titlebar.*.height, textures.reliefs.flat)),
        };
    }

    fn release(back: Back) void {
        if (back.image) |image| image.release();
    }

    /// With edges around it.
    fn piece(back: Back, x: c_int, width: c_int, height: c_int) ?*Image {
        if (back.image) |whole| {
            if (c.RGetSubImage(@ptrCast(whole), x, 0, cast(c_uint, @max(1, width)), cast(c_uint, @max(1, height)))) |part| {
                c.RBevelImage(part, c.RBEV_RAISED2);
                return @ptrCast(part);
            }
        }
        const image = blank(width, height, paint.colorOf(back.texture.any.color)) orelse return null;
        if (back.texture.any.type == textures.kinds.solid) paint.drawBevel(.init(image), &back.texture.solid);
        return image;
    }
};

/// Only with -Dmodelock.
pub const has_language = @hasDecl(c, "XKB_BUTTON_HINT");

fn languageButton(frame: *const framewin.Frame) [*c]cores.Core {
    return if (has_language) frame.language_button else null;
}

/// The buttons are windows of their own, which are not there if they are not
/// wanted or if the title bar is too short.
pub const Shown = struct {
    left: bool,
    language: bool,
    right: bool,

    pub fn of(frame: *const framewin.Frame) Shown {
        const flags = &frame.flags;
        return .{
            .left = frame.left_button != null and !flags.hide_left_button and !flags.lbutton_dont_fit,
            .language = has_language and frame.language_button != null and !flags.hide_language_button and !flags.languagebutton_dont_fit,
            .right = frame.right_button != null and !flags.hide_right_button and !flags.rbutton_dont_fit,
        };
    }
};

fn renderTitle(frame: *const framewin.Frame, back: Back) ?*Image {
    const titlebar: *cores.Core = frame.titlebar;
    const new_style = preferences.new_style == preferences.titlebars.new;
    const shown: Shown = .of(frame);

    var start: c_int = 0;
    if (new_style) {
        if (shown.left) start += frame.left_button.*.width;
        if (shown.language) start += languageButton(frame).*.width;
    }
    const image = back.piece(start, titlebar.width, titlebar.height) orelse return null;
    if (frame.title == null) return image;

    // Where the text may be
    var left: c_int = 6;
    var right: c_int = 6;
    if (!new_style) {
        if (shown.left) left += frame.left_button.*.width + 3;
        if (shown.language) left += languageButton(frame).*.width;
        if (shown.right) right += frame.right_button.*.width + 3;
    }
    const all_buttons = new_style or (shown.left and (shown.language or !has_language) and shown.right);

    const shortened = fonts.shorten(fonts.get(frame.font.*), frame.title, titlebar.width - left - right);
    defer common.free(shortened);
    const title = paint.textOf(shortened);
    const font = fonts.get(frame.font.*);
    const w = font.width(title);
    const x = switch (frame.flags.justification) {
        preferences.justification.left => left,
        preferences.justification.right => titlebar.width - w - right,
        // Not below the buttons on the left if there are more of them
        else => if (all_buttons)
            @max(left, @divTrunc(titlebar.width - w, 2))
        else
            left + @divTrunc(titlebar.width - w - left - right, 2),
    };

    const h = font.height;
    const least = frame.title_min_height.*;
    const most = frame.title_max_height.*;
    var y = frame.title_clearance.* + c.TITLEBAR_EXTEND_SPACE;
    if (y * 2 + h > most) y = @divTrunc(most - h, 2);
    if (y * 2 + h < least) y = @divTrunc(least - h, 2);

    // Some fonts start one pixel too far to the left
    const area: render.Rect = .{ .x = x - 1, .y = y, .w = w + 2, .h = h };
    Canvas.init(image).clipped(area).text(font, x, y, title, paint.colorOf(frame.title_color[frame.flags.state]));
    return image;
}

fn renderButton(frame: *const framewin.Frame, button: *const cores.Core, back: Back, pushed: bool) ?*Image {
    const widget: *const textures.Solid = frame.screen_ptr.*.widget_texture;
    const w = button.width;
    const h = button.height;

    const image = switch (preferences.new_style) {
        preferences.titlebars.new => back.piece(if (button == @as(?*const cores.Core, frame.right_button))
            frame.core.*.width + 1 - w
        else if (button == @as(?*const cores.Core, languageButton(frame)) and Shown.of(frame).left)
            frame.left_button.*.width
        else
            0, w, h),
        else => |style| solid: {
            const image = blank(w, h, paint.colorOf(if (style == preferences.titlebars.old) widget.normal else widget.dark)) orelse return null;
            paint.drawBevel(.init(image), widget);
            break :solid image;
        },
    } orelse return null;
    const canvas: Canvas = .init(image);

    if (pushed) switch (preferences.new_style) {
        preferences.titlebars.new => {
            canvas.fill(.{ .x = 0, .y = 0, .w = w, .h = h }, paint.black);
            canvas.fill(.{ .x = 1, .y = 1, .w = w - 2, .h = h - 2 }, paint.white);
        },
        preferences.titlebars.old => {
            canvas.fill(.{ .x = 0, .y = 0, .w = w, .h = h }, paint.white);
            canvas.line(0, 0, w - 1, 0, paint.black);
            canvas.line(0, 0, 0, h - 1, paint.black);
        },
        else => canvas.fill(.{ .x = 0, .y = 0, .w = w - 2, .h = h - 2 }, paint.black),
    };

    if (button == @as(?*const cores.Core, languageButton(frame))) {
        drawLanguage(frame, canvas, pushed);
    } else {
        const symbol = if (button == @as(?*const cores.Core, frame.left_button)) frame.lbutton_image else frame.rbutton_image;
        if (symbol != null) {
            if (symbol.*.picture) |picture| drawSymbol(frame, canvas, @ptrCast(@alignCast(picture)), pushed);
        }
    }
    return image;
}

fn drawSymbol(frame: *const framewin.Frame, canvas: Canvas, symbol: *const Image, pushed: bool) void {
    // There can be a second one beside it, for the pushed button
    const double = symbol.width >= symbol.height * 2;
    const width = if (double) @divTrunc(symbol.width, 2) else symbol.width;
    const skipped = if (double and pushed) width else 0;
    const moved: i32 = if (pushed) 1 else 0;
    const x = @divTrunc(canvas.image.width - width, 2) + moved;
    const y = @divTrunc(canvas.image.height - symbol.height, 2) + moved;
    const part = canvas.clipped(.{ .x = x, .y = y, .w = width, .h = symbol.height });

    const color: ?Color = switch (preferences.new_style) {
        preferences.titlebars.new => if (pushed) paint.black else paint.colorOf(frame.title_color[frame.flags.state]),
        preferences.titlebars.old => if (pushed) paint.darkGray(frame.screen_ptr) else null,
        else => null,
    };
    if (color != null and symbol.channels() == 4)
        part.stencil(symbol, x - skipped, y, color.?)
    else
        part.draw(symbol, x - skipped, y);
}

/// Two letters for the keyboard layout.
fn drawLanguage(frame: *const framewin.Frame, canvas: Canvas, pushed: bool) void {
    if (!has_language) return;
    const label = paint.textOf(&frame.language_label);
    if (label.len == 0) return;
    const start: i32 = if (pushed) 2 else 1;
    const area: render.Rect = .{ .x = start, .y = start, .w = canvas.image.width - 3, .h = canvas.image.height - 3 };
    if (area.isEmpty()) return;

    const font = fonts.system(.bold, @divTrunc(fonts.get(frame.font.*).height * 55, 100));

    const color: Color = switch (preferences.new_style) {
        preferences.titlebars.new => if (pushed) paint.black else paint.colorOf(frame.title_color[frame.flags.state]),
        preferences.titlebars.old => if (pushed) paint.darkGray(frame.screen_ptr) else paint.black,
        else => .{ .red = 0xc0, .green = 0xc0, .blue = 0xc0, .alpha = 255 },
    };
    const x = area.x + @divTrunc(area.w - font.width(label), 2);
    const y = area.y + @divTrunc(area.h - font.height, 2);
    canvas.clipped(area).text(font, x, y, label, color);
}

fn renderResizebar(frame: *const framewin.Frame) ?*Image {
    const texture: *textures.Texture = frame.resizebar_texture[0];
    const w = frame.resizebar.*.width;
    const h = frame.resizebar.*.height;
    // Where the parts meet that resize in one and in two directions
    const first: i32 = frame.resizebar_corner_width;
    const second = w - first - 2;

    if (texture.any.type == textures.kinds.solid) {
        const image = blank(w, h, paint.colorOf(texture.any.color)) orelse return null;
        const canvas: Canvas = .init(image);
        const light = paint.colorOf(texture.solid.light);
        const dim = paint.colorOf(texture.solid.dim);
        canvas.line(0, 0, w, 0, dim);
        canvas.line(0, 1, w, 1, light);
        for ([_]i32{ first, second }) |x| {
            canvas.line(x, 2, x, h, dim);
            canvas.line(x + 1, 2, x + 1, h, light);
        }
        return image;
    }

    const image: *Image = @ptrCast(textures.wTextureRenderImage(texture, w, h, textures.reliefs.flat) orelse return null);
    const light: Color = .{ .red = 80, .green = 80, .blue = 80, .alpha = 0 };
    const dark: Color = .{ .red = 40, .green = 40, .blue = 40, .alpha = 0 };
    image.line(.subtract, 0, 0, w - 1, 0, dark);
    image.line(.add, 0, 1, w - 1, 1, light);
    for ([_]i32{ first, second }) |x| {
        image.line(.subtract, x, 2, x, h - 1, dark);
        image.line(.add, x + 1, 2, x + 1, h - 1, light);
    }
    return image;
}
