//! The panel with the icons of all windows, for switching between them with the
//! keyboard. The window is always painted as a whole.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const fonts = @import("fonts.zig");
const paint = @import("paint.zig");
const present = @import("present.zig");
const render = @import("render");
const Canvas = render.Canvas;
const Image = render.Image;

/// What is left free on a screen that is too small for all of the icons.
const screen_margin = 2 * 20;

const Entry = struct {
    window: *c.WWindow,
    icon: ?*c.RImage = null,
    dim: bool = false,
};

const Panel = struct {
    screen: *c.WScreen,
    entries: []Entry,
    /// -1 if the window that has the focus is not among them.
    current: i32,
    first_visible: i32 = 0,
    visible_count: i32,
    /// None if the user does not want to see a panel.
    window: c.Window = c.None,
    look: Look = undefined,

    fn count(panel: *const Panel) i32 {
        return @intCast(panel.entries.len);
    }

    fn at(panel: *const Panel, index: i32) *Entry {
        return &panel.entries[@intCast(index)];
    }

    fn indexAt(panel: *const Panel, x: i32, y: i32) ?i32 {
        const look = panel.look;
        const icons: render.Rect = .{ .x = look.border, .y = look.border, .w = panel.visible_count * look.tile_size, .h = look.tile_size };
        return if (icons.contains(x, y)) panel.first_visible + @divTrunc(x - look.border, look.tile_size) else null;
    }
};

const Look = struct {
    /// With it the panel has a shape and the title is below the icon.
    back: ?*Image,
    /// What is behind the icon of the current window.
    tile: ?*c.RImage,
    font: ?*c.WMFont,
    w: i32,
    h: i32,
    tile_size: i32,
    border: i32,
    label_h: i32,
};

export fn wInitSwitchPanel(screen: *c.WScreen, current: *c.WWindow, class_only: c.Bool) ?*Panel {
    const visible = c.wPreferences.swtileImage != null;
    const entries = listWindows(screen, visible, class_only != 0);
    if (entries.len == 0) return null;

    const head = c.wGetHeadForPointerLocation(screen);
    const head_w: i32 = @intCast(c.wGetRectForHead(screen, head).size.width);
    const icon_size: i32 = c.wPreferences.switch_panel_icon_size;
    const tile_size: i32 = @intFromFloat(@as(f32, @floatFromInt(icon_size)) * 1.2 + 0.5);
    const all: i32 = @intCast(entries.len);
    const panel = gpa.create(Panel) catch common.oom();
    panel.* = .{
        .screen = screen,
        .entries = entries,
        .current = for (entries, 0..) |entry, i| {
            if (entry.window == current) break @intCast(i);
        } else -1,
        .visible_count = if (all * tile_size > head_w) @max(1, @divTrunc(head_w - screen_margin, tile_size)) else all,
    };
    if (!visible) return panel;

    for (entries) |*entry| entry.icon = iconOf(screen, entry.window, icon_size, tile_size);
    const border = scaled(screen, 10);
    const label_h = scaled(screen, 25);
    const w = panel.visible_count * tile_size + 2 * border;
    const h = label_h + tile_size + 2 * border;
    const back = if (c.wPreferences.swbackImage[8] != null) stretchBack(w, h) else null;
    panel.look = .{
        .back = back,
        .tile = c.RScaleImage(c.wPreferences.swtileImage, @intCast(tile_size), @intCast(tile_size)),
        .font = c.WMBoldSystemFontOfSize(screen.wmscreen, scaled(screen, 12)),
        .w = w,
        .h = if (back == null) h + label_gap else h,
        .tile_size = tile_size,
        .border = border,
        .label_h = label_h,
    };

    const place = c.wGetPointToCenterRectInHead(screen, head, w, panel.look.h);
    panel.window = present.createWindow(
        screen,
        "",
        .{ .x = place.x, .y = place.y, .w = w, .h = panel.look.h },
        c.ButtonPressMask | c.ButtonReleaseMask | c.PointerMotionMask,
    );
    if (back) |image| present.setShape(panel.window, image, 250);
    // The first selection shows it
    return panel;
}

/// Sizes are for a system font of 15 pixels.
fn scaled(screen: *c.WScreen, value: f64) i32 {
    var w: c_int = undefined;
    var h: c_int = undefined;
    c.WMGetScaleBaseFromSystemFont(screen.wmscreen, &w, &h);
    return @intFromFloat(value / 15.0 * @as(f64, @floatFromInt(h)) + 0.5);
}

export fn wSwitchPanelDestroy(panel: *Panel) void {
    if (panel.window != c.None) {
        // The pointer enters what is below. That must not change the focus.
        present.ignoreFocusEvents(panel.screen, true);
        _ = c.XUnmapWindow(c.dpy, panel.window);
        present.ignoreFocusEvents(panel.screen, false);
        _ = c.XDestroyWindow(c.dpy, panel.window);

        for (panel.entries) |entry| c.RReleaseImage(entry.icon);
        if (panel.look.back) |image| image.release();
        c.RReleaseImage(panel.look.tile);
        c.WMReleaseFont(panel.look.font);
    }
    gpa.free(panel.entries);
    gpa.destroy(panel);
}

export fn wSwitchPanelGetWindow(panel: *const Panel) c.Window {
    return panel.window;
}

export fn wSwitchPanelSelectNext(panel: *Panel, back: c_int, ignore_minimized: c_int, class_only: c.Bool) ?*c.WWindow {
    const start = panel.current;
    const before: ?*c.WWindow = if (start >= 0) panel.at(start).window else null;
    const count = panel.count();
    const skip_hidden = ignore_minimized != 0 and c.wPreferences.cycle_ignore_minimized != 0 and
        focusOf(panel.at(@mod(start, count)).window) != .hidden;

    for (0..panel.entries.len) |_| {
        panel.current = @mod(panel.current + @as(i32, if (back != 0) -1 else 1), count);
        if (panel.current == start) break;
        const window = panel.at(panel.current).window;
        if (class_only != 0 and !sameClass(window, before)) continue;
        if (skip_hidden and focusOf(window) == .hidden) continue;
        break;
    }

    for (panel.entries) |*entry| entry.dim = class_only != 0 and !sameClass(entry.window, before);
    return select(panel);
}

export fn wSwitchPanelSelectFirst(panel: *Panel, back: c_int) *c.WWindow {
    panel.current = if (back != 0) panel.count() - 1 else 0;
    for (panel.entries) |*entry| entry.dim = false;
    return select(panel);
}

/// The window whose icon the pointer has moved to, if that is a new one, or
/// whose icon was clicked.
export fn wSwitchPanelHandleEvent(panel: *Panel, event: *const c.XEvent) ?*c.WWindow {
    if (panel.window == c.None or event.xany.window != panel.window) return null;
    const clicked = event.type == c.ButtonRelease and event.xbutton.button == c.Button1;
    const x, const y = if (clicked)
        .{ event.xbutton.x, event.xbutton.y }
    else if (event.type == c.MotionNotify)
        .{ event.xmotion.x, event.xmotion.y }
    else
        return null;
    const index = panel.indexAt(x, y) orelse return null;
    if (index == panel.current and !clicked) return null;
    panel.current = index;
    for (panel.entries) |*entry| entry.dim = false;
    return select(panel);
}

fn select(panel: *Panel) *c.WWindow {
    // Scrolls no further than necessary
    panel.first_visible = std.math.clamp(panel.first_visible, panel.current - panel.visible_count + 1, panel.current);
    if (panel.window != c.None) {
        draw(panel);
        _ = c.XMapWindow(c.dpy, panel.window);
    }
    return panel.at(panel.current).window;
}

// Windows

const Focus = enum { never, hidden, possible };

fn focusOf(window: *c.WWindow) Focus {
    const all_workspaces = c.wPreferences.cycle_all_workspaces != 0;
    const screen = window.screen_ptr;
    if (!all_workspaces and window.frame.*.workspace != screen.*.current_workspace) return .never;
    if (c.wPreferences.cycle_active_head_only != 0 and c.wGetHeadForWindow(window) != c.wGetHeadForPointerLocation(screen)) return .never;
    if (hasAttribute(window, "no_focusable")) return .never;
    const flags = window.flags;
    if (flags.mapped) return .possible;
    return if (flags.shaded or flags.miniaturized or flags.hidden or all_workspaces) .hidden else .never;
}

/// WFLAGP()
fn hasAttribute(window: *const c.WWindow, comptime name: []const u8) bool {
    return if (@field(window.defined_user_flags, name)) @field(window.user_flags, name) else @field(window.client_flags, name);
}

fn sameClass(a: *const c.WWindow, b: ?*const c.WWindow) bool {
    const other = b orelse return false;
    if (a.wm_class == null or other.wm_class == null) return false;
    return std.mem.eql(u8, paint.textOf(a.wm_class), paint.textOf(other.wm_class));
}

/// Those that had the focus last come first.
fn listWindows(screen: *c.WScreen, include_unmapped: bool, class_only: bool) []Entry {
    var list: std.ArrayList(Entry) = .empty;
    var next: ?*c.WWindow = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (focusOf(window) == .never) continue;
        if (!window.flags.mapped and !window.flags.shaded and !include_unmapped) continue;
        if (class_only and !sameClass(window, screen.focused_window)) continue;
        if (hasAttribute(window, "skip_switchpanel")) continue;
        list.append(gpa, .{ .window = window }) catch common.oom();
    }
    return list.toOwnedSlice(gpa) catch common.oom();
}

/// Windows of a group may have icons of their own, like those of a browser and
/// its addons. That of the application follows, then the configured one.
fn iconOf(screen: *c.WScreen, window: *c.WWindow, size: i32, tile_size: i32) ?*c.RImage {
    const image = own: {
        if (!hasAttribute(window, "always_user_icon")) {
            if (window.net_icon_image != null) break :own c.RRetainImage(window.net_icon_image);
            const application: ?*c.WApplication = c.wApplicationOf(window.main_window);
            if (application) |app| if (app.app_icon != null) {
                const icon: ?*c.WIcon = app.app_icon.*.icon;
                if (icon != null and icon.?.file_image != null) break :own c.RRetainImage(icon.?.file_image);
            };
        }
        break :own c.get_icon_image(screen, window.wm_instance, window.wm_class, tile_size);
    };
    return c.wIconValidateIconSize(image, size);
}

// Painting

/// Between the icons and the title, if there is no picture behind them.
const label_gap = 5;

fn draw(panel: *const Panel) void {
    const look = panel.look;
    const screen = panel.screen;
    const image = image: {
        if (look.back) |back| break :image back.clone() catch return;
        const plain = Image.create(@intCast(look.w), @intCast(look.h), .rgba) catch return;
        plain.fill(paint.colorOf(screen.gray));
        break :image plain;
    };
    defer image.release();

    var i = panel.first_visible;
    while (i < panel.first_visible + panel.visible_count) : (i += 1) {
        const entry = panel.at(i);
        const x = look.border + (i - panel.first_visible) * look.tile_size;
        if (i == panel.current) if (look.tile) |tile| {
            c.RCombineArea(@ptrCast(image), tile, 0, 0, @intCast(tile.width), @intCast(tile.height), x, look.border);
        };
        const icon: *c.RImage = entry.icon orelse continue;
        const opacity: c_int = if (focusOf(entry.window) == .hidden) 50 else if (entry.dim) 75 else 255;
        c.RCombineAreaWithOpaqueness(
            @ptrCast(image),
            icon,
            0,
            0,
            @intCast(icon.width),
            @intCast(icon.height),
            x + @divTrunc(look.tile_size - icon.width, 2),
            look.border + @divTrunc(look.tile_size - icon.height, 2),
            opacity,
        );
    }

    drawTitle(panel, .init(image));
    present.setBackground(screen, panel.window, image);
}

fn drawTitle(panel: *const Panel, canvas: Canvas) void {
    const look = panel.look;
    const font = fonts.get(look.font);
    const title: [*c]const u8 = panel.at(panel.current).window.frame.*.title;
    const available = look.w - 2 * look.border;
    const shortened: [*c]u8 = if (title != null) c.ShrinkString(look.font, title, available) else null;
    defer if (shortened != null) c.wfree(shortened);
    const string = paint.textOf(shortened);

    if (look.back == null) {
        const label: render.Rect = .{ .x = look.border, .y = look.border + look.tile_size + label_gap, .w = available, .h = look.label_h };
        frame(canvas, .{ .x = 0, .y = 0, .w = look.w, .h = look.h });
        canvas.fill(label, paint.colorOf(panel.screen.darkGray));
        canvas.clipped(label).text(font, label.x + 5, label.y + 1 + @divTrunc(label.h - 3 - font.height, 2), string, paint.white);
        return frame(canvas, label);
    }
    const text_w = font.width(string);
    const centered = look.border + (panel.current - panel.first_visible) * look.tile_size + @divTrunc(look.tile_size, 2) - @divTrunc(text_w, 2);
    const x = if (std.mem.eql(u8, string, paint.textOf(title)))
        @max(look.border, @min(centered, look.w - look.border - text_w))
    else
        look.border;
    canvas.text(font, x, look.h - look.border - look.label_h + @divTrunc(font.height, 2), string, paint.white);
}

fn frame(canvas: Canvas, r: render.Rect) void {
    canvas.line(r.x, r.y, r.x + r.w - 1, r.y, paint.black);
    canvas.line(r.x, r.y + r.h - 1, r.x + r.w - 1, r.y + r.h - 1, paint.black);
    canvas.line(r.x, r.y, r.x, r.y + r.h - 1, paint.black);
    canvas.line(r.x + r.w - 1, r.y, r.x + r.w - 1, r.y + r.h - 1, paint.black);
}

/// The picture is cut in nine parts. The corners keep their size.
///     0 1 2
///     3 4 5
///     6 7 8
fn stretchBack(w: i32, h: i32) ?*Image {
    const parts = &c.wPreferences.swbackImage;
    const left = parts[0].*.width;
    const top = parts[0].*.height;
    const inner_w = w - left - parts[2].*.width;
    const inner_h = h - top - parts[6].*.height;
    if (inner_w <= 0 or inner_h <= 0) return null;
    const right = w - parts[2].*.width;
    const bottom = h - parts[6].*.height;

    const image = Image.create(@intCast(w), @intCast(h), .rgba) catch return null;
    image.fill(paint.black);
    put(image, parts[1], inner_w, top, left, 0);
    put(image, parts[7], inner_w, h - bottom, left, bottom);
    put(image, parts[3], left, inner_h, 0, top);
    put(image, parts[5], w - right, inner_h, right, top);
    put(image, parts[4], inner_w, inner_h, left, top);
    put(image, parts[0], left, top, 0, 0);
    put(image, parts[2], w - right, top, right, 0);
    put(image, parts[6], left, h - bottom, 0, bottom);
    put(image, parts[8], w - right, h - bottom, right, bottom);
    return image;
}

fn put(image: *Image, part: *c.RImage, w: i32, h: i32, x: i32, y: i32) void {
    const fits = part.width == w and part.height == h;
    const stretched: *c.RImage = if (fits) c.RRetainImage(part) else c.RSmoothScaleImage(part, @intCast(w), @intCast(h)) orelse return;
    defer c.RReleaseImage(stretched);
    c.RCopyArea(@ptrCast(image), stretched, 0, 0, @intCast(w), @intCast(h), x, y);
}
