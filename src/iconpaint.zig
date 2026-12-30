//! What the icons look like: miniwindows, the icons of applications, the dock,
//! the clip and the drawers. An icon is always painted as a whole.

const std = @import("std");
const common = @import("common.zig");
const drawers = @import("drawers.zig");
const c = common.c;
const fonts = @import("fonts.zig");
const icons = @import("icon.zig");
const objects = @import("x11/objects.zig");
const paint = @import("paint.zig");
const preferences = @import("preferences.zig");
const present = @import("x11/present.zig");
const applications = @import("application.zig");
const cores = @import("x11/window.zig");
const appicons = @import("appicon.zig");
const docks = @import("dock.zig");
const screens = @import("screen.zig");
const textures = @import("texture.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const render = @import("render");
const Canvas = render.Canvas;
const Color = render.Color;
const Image = render.Image;

/// There is a colour of the title for each of them.
pub const clip_look = struct {
    pub const normal: c_int = 0;
    pub const collapsed: c_int = 1;
};

pub fn wIconPaint(icon: ?*icons.Icon) void {
    const painted = icon orelse return;
    const core: *cores.Core = painted.core orelse return;
    const image = renderPicture(painted) orelse return;
    defer image.release();
    const canvas: Canvas = .init(image);

    if (painted.show_title) drawTitle(painted, canvas);
    if (appIconOf(core)) |aicon| {
        if (aicon == @as(?*appicons.AppIcon, core.screen_ptr.*.clip_icon))
            drawClip(aicon, canvas)
        else if (drawers.wIsADrawer(aicon) != 0)
            drawDrawer(aicon, canvas)
        else
            drawAppIcon(aicon, canvas);
    }
    if (painted.selected) drawSelection(canvas, painted.step);

    present.setBackground(core.screen_ptr.*.rcontext.?, core.window, image);
}

/// Only the tile and the picture on it. The caller has to release it.
pub fn wIconRenderPicture(icon: *icons.Icon) ?*c.RImage {
    return @ptrCast(renderPicture(icon));
}

fn appIconOf(core: *const cores.Core) ?*appicons.AppIcon {
    return switch (core.descriptor.parent_type) {
        .app_icon, .dock_icon => @ptrCast(@alignCast(core.descriptor.parent)),
        else => null,
    };
}

fn renderPicture(icon: *const icons.Icon) ?*Image {
    const screen: *const screens.Screen = icon.core.*.screen_ptr;
    const tile: ?*c.RImage = switch (icon.tile_type) {
        icons.tiles.clip => screen.clip_tile,
        icons.tiles.drawer => screen.drawer_tile,
        else => screen.icon_tile,
    };
    const image: *c.RImage = c.RCloneImage(tile orelse screen.icon_tile) orelse return null;

    // The window of a dockapp covers the tile
    if (icon.icon_win == c.None and icon.file_image != null) {
        const picture: *c.RImage = icon.file_image;
        const size: c_int = preferences.icon_size;
        const above = if (icon.show_title) fonts.get(screen.icon_title_font).height else 0;
        const w = @min(size, picture.width);
        const h = if (picture.height + above > size) size - above else picture.height;
        if (h > 0) c.RCombineArea(
            image,
            picture,
            @divTrunc(picture.width - w, 2),
            @divTrunc(picture.height - h, 2),
            @intCast(w),
            @intCast(h),
            @divTrunc(size - w, 2),
            above + @divTrunc(size - above - h, 2),
        );
    }

    if (icon.shadowed) {
        const light = paint.colorOf(screen.icon_back_texture.*.light);
        const veil: c.RColor = .{ .red = light.red, .green = light.green, .blue = light.blue, .alpha = 150 };
        c.RClearImage(image, &veil);
    }
    if (icon.highlighted) {
        const lighter: c.RColor = .{ .red = 0, .green = 0, .blue = 0, .alpha = 160 };
        c.RLightImage(image, &lighter);
    }
    return @ptrCast(image);
}

fn drawTitle(icon: *const icons.Icon, canvas: Canvas) void {
    const screen: *const screens.Screen = icon.core.*.screen_ptr;
    const font = fonts.get(screen.icon_title_font);
    const back: *const textures.Solid = screen.icon_title_texture;
    const w = canvas.image.width;
    const bottom = font.height + 1;
    canvas.fill(.{ .x = 0, .y = 0, .w = w, .h = bottom }, paint.colorOf(back.normal));
    canvas.line(0, 0, w, 0, paint.colorOf(back.light));
    canvas.line(0, 0, 0, bottom, paint.colorOf(back.light));
    canvas.line(w - 1, 0, w - 1, bottom, paint.colorOf(back.dim));

    if (icon.icon_name == null) return;
    const shortened = fonts.shorten(fonts.get(screen.icon_title_font), icon.icon_name, w - 4);
    defer common.free(shortened);
    const title = paint.textOf(shortened);
    const length = font.width(title);
    const x = if (length > w - 4) w - 4 - length else @divTrunc(w - length, 2);
    canvas.text(font, x, 1, title, paint.colorOf(screen.icon_title_color));
}

fn drawAppIcon(aicon: *const appicons.AppIcon, canvas: Canvas) void {
    const screen: *const screens.Screen = aicon.icon.*.core.*.screen_ptr;

    if (@hasDecl(c, "WS_INDICATOR") and aicon.docked and screen.dock != null and aicon.dock == screen.dock and aicon.yindex == 0)
        drawWorkspaceNumber(screen, canvas);

    const dot = @max(1, @divTrunc(canvas.image.width, 64));
    if (aicon.docked and !aicon.running and aicon.command != null) {
        for ([_]i32{ 4, 9, 14 }) |x| drawDot(canvas, x * dot, dot);
    } else if (@hasDecl(c, "HIDDENDOT") and isHidden(aicon)) {
        drawDot(canvas, 4 * dot, dot);
    }

    if (aicon.omnipresent) {
        const texture: *const textures.Solid = screen.icon_title_texture;
        canvas.convex(&.{ .{ 1, 1 }, .{ 12, 1 }, .{ 1, 12 } }, paint.colorOf(texture.normal));
        canvas.line(0, 0, 0, 12, paint.colorOf(texture.light));
        canvas.line(0, 0, 12, 0, paint.colorOf(texture.light));
    }
    if (aicon.launching) drawStipple(canvas);
}

fn isHidden(aicon: *const appicons.AppIcon) bool {
    const owner: *windows.Window = aicon.icon.*.owner orelse return false;
    const application: *applications.Application = objects.wApplicationOf(owner.main_window) orelse return false;
    return application.flags.hidden;
}

fn drawWorkspaceNumber(screen: *const screens.Screen, canvas: Canvas) void {
    var buffer: [32]u8 = undefined;
    const current = screen.current_workspace;
    const string = std.fmt.bufPrint(&buffer, "{d} [ {d} ]", .{ current + 1, @divTrunc(current, 10) + 1 }) catch return;
    const font = fonts.get(screen.icon_title_font);
    canvas.text(font, 4, 3, string, paint.black);
    canvas.text(font, 3, 2, string, paint.white);
}

/// One of those at the bottom that say that an application is not running.
fn drawDot(canvas: Canvas, x: i32, size: i32) void {
    const y = canvas.image.height - 6 * size;
    canvas.fill(.{ .x = x, .y = y, .w = 3 * size, .h = 2 * size }, paint.white);
    canvas.fill(.{ .x = x, .y = y, .w = 2 * size, .h = size }, paint.black);
    canvas.fill(.{ .x = x, .y = y + size, .w = size, .h = size }, paint.black);
}

/// While an application starts.
fn drawStipple(canvas: Canvas) void {
    const w = canvas.image.width;
    var y: i32 = 0;
    while (y < canvas.image.height) : (y += 1) {
        var x: i32 = 1 - @mod(y, 2);
        while (x < w) : (x += 2) canvas.fill(.{ .x = x, .y = y, .w = 1, .h = 1 }, paint.white);
    }
}

fn drawClip(aicon: *const appicons.AppIcon, canvas: Canvas) void {
    const screen: *const screens.Screen = aicon.icon.*.core.*.screen_ptr;
    const normal = paint.colorOf(screen.clip_title_color[clip_look.normal]);
    const size = canvas.image.width;
    const corner = @divTrunc(c.CLIP_BUTTON_SIZE * size, 64);

    // There are no workspaces yet when the clip is created
    if (screen.workspace_count > 0) {
        const workspace: *const workspaces.Workspace = screen.workspaces[@intCast(screen.current_workspace)];
        const collapsed = !preferences.flags.noclip and workspace.clip != null and workspace.clip.*.collapsed;
        const color = if (collapsed) paint.colorOf(screen.clip_title_color[clip_look.collapsed]) else normal;
        const font = fonts.get(screen.clip_title_font);
        if (preferences.show_clip_title != 0)
            canvas.text(font, corner, size - font.height - 3, paint.textOf(workspace.name), color);
        var buffer: [16]u8 = undefined;
        const number = std.fmt.bufPrint(&buffer, "{d}", .{screen.current_workspace + 1}) catch unreachable;
        canvas.text(font, @divTrunc(@divTrunc(size, 2) - font.width(number), 2), 2, number, color);
    }
    if (aicon.launching) drawStipple(canvas);

    // The buttons for the previous and the next workspace
    const dock: ?*const docks.Dock = aicon.dock;
    const back = dock != null and dock.?.lclip_button_pushed;
    const forward = dock != null and dock.?.rclip_button_pushed;
    if (forward)
        canvas.convex(&.{ .{ size - corner + 1, 1 }, .{ size - 2, 1 }, .{ size - 2, corner - 1 } }, paint.white)
    else if (back)
        canvas.convex(&.{ .{ 1, size - corner }, .{ corner, size - 2 }, .{ 1, size - 2 } }, paint.white);
    const arrow = corner - 15;
    drawArrow(canvas, .{ .{ size - 5 - arrow, 5 }, .{ size - 6, 5 }, .{ size - 6, 4 + arrow } }, if (forward) paint.black else normal);
    drawArrow(canvas, .{ .{ 5, size - 5 - arrow }, .{ 5, size - 6 }, .{ 4 + arrow, size - 6 } }, if (back) paint.black else normal);
}

fn drawDrawer(aicon: *const appicons.AppIcon, canvas: Canvas) void {
    const screen: *const screens.Screen = aicon.icon.*.core.*.screen_ptr;
    const dock: *const docks.Dock = aicon.dock;
    const size = canvas.image.width;
    const middle = @divTrunc(size, 2);
    const color = paint.colorOf(screen.clip_title_color[if (dock.collapsed) clip_look.collapsed else clip_look.normal]);
    const flat: i32, const tip: i32 = if (dock.on_right_side) .{ 10, 5 } else .{ size - 11, size - 6 };
    drawArrow(canvas, .{ .{ flat, middle - 5 }, .{ flat, middle + 5 }, .{ tip, middle } }, color);
}

/// With its edges.
fn drawArrow(canvas: Canvas, p: [3][2]i32, color: Color) void {
    canvas.convex(&p, color);
    for (p, [_][2]i32{ p[1], p[2], p[0] }) |a, b| canvas.line(a[0], a[1], b[0], b[1], color);
}

/// Dashes along the edge. They move if the step changes.
fn drawSelection(canvas: Canvas, step: u8) void {
    const right = canvas.image.width - 1;
    const bottom = canvas.image.height - 1;
    var i: i32 = 0;
    while (i < 2 * (right + bottom)) : (i += 1) {
        const x, const y = if (i < right)
            .{ i, 0 }
        else if (i < right + bottom)
            .{ right, i - right }
        else if (i < 2 * right + bottom)
            .{ 2 * right + bottom - i, bottom }
        else
            .{ 0, 2 * (right + bottom) - i };
        const color = if (@mod(i + step, 8) < 4) paint.white else paint.black;
        canvas.fill(.{ .x = x, .y = y, .w = 1, .h = 1 }, color);
    }
}
