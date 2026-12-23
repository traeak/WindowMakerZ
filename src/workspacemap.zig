//! The workspace map: small pictures of the workspaces at the lower edge of the
//! screen, to choose one of them.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const fonts = @import("fonts.zig");
const paint = @import("paint.zig");
const present = @import("present.zig");
const render = @import("render");
const Canvas = render.Canvas;
const Image = render.Image;
const Rect = render.Rect;

/// How much smaller the pictures are than the screen.
const ratio = 10;
const separator = 12;
/// The height of the line above the pictures.
const line_h = 5;
const per_row = 5;
const per_page = 2 * per_row;

const Map = struct {
    screen: *c.WScreen,
    window: c.Window = c.None,
    w: i32,
    h: i32,
    page: i32 = 0,
    /// The workspace where the button was pressed.
    pressed: ?i32 = null,

    fn count(map: *const Map) i32 {
        return @min(per_page, map.screen.workspace_count - map.page * per_page);
    }

    /// Where the picture is. The name is above.
    fn placeOf(map: *const Map, index: i32) Rect {
        const w = @divTrunc(map.screen.scr_width, ratio);
        const h = @divTrunc(map.screen.scr_height, ratio);
        const columns = @min(per_row, map.count());
        const gap = @divTrunc(map.w - columns * w, columns + 1);
        return .{
            .x = @mod(index, per_row) * (w + gap) + gap,
            .y = line_h + separator + @divTrunc(index, per_row) * (h + 2 * separator) + nameHeight(map.screen),
            .w = w,
            .h = h,
        };
    }

    fn workspaceAt(map: *const Map, x: i32, y: i32) ?i32 {
        var i: i32 = 0;
        while (i < map.count()) : (i += 1) {
            if (map.placeOf(i).contains(x, y)) return map.page * per_page + i;
        }
        return null;
    }

    fn showPage(map: *Map, page: i32) void {
        if (page < 0 or page == map.page or page * per_page >= map.screen.workspace_count) return;
        map.page = page;
        map.pressed = null;
        draw(map);
    }
};

fn nameHeight(screen: *c.WScreen) i32 {
    return fonts.get(screen.info_text_font).height;
}

/// Keeps a picture of the current workspace.
export fn wWorkspaceMapUpdate(screen: *c.WScreen) void {
    const contents: *c.RXImage = c.RGetXImage(screen.rcontext, screen.root_win, 0, 0, @intCast(screen.scr_width), @intCast(screen.scr_height)) orelse return;
    defer c.RDestroyXImage(screen.rcontext, contents);
    const image: *c.RImage = c.RCreateImageFromXImage(screen.rcontext, contents.image, null) orelse return;
    defer c.RReleaseImage(image);
    const small = c.RSmoothScaleImage(image, @intCast(@divTrunc(screen.scr_width, ratio)), @intCast(@divTrunc(screen.scr_height, ratio))) orelse return;
    const workspace: *c.WWorkspace = screen.workspaces[@intCast(screen.current_workspace)];
    c.RReleaseImage(workspace.map);
    workspace.map = small;
}

export fn StartWorkspaceMap(screen: *c.WScreen) void {
    if (screen.workspace_count == 0) return;
    // Before the map covers a part of it
    wWorkspaceMapUpdate(screen);

    const rows: i32 = if (screen.workspace_count > per_row) 2 else 1;
    const h = line_h + nameHeight(screen) + rows * (@divTrunc(screen.scr_height, ratio) + 2 * separator);
    var map: Map = .{ .screen = screen, .w = screen.scr_width, .h = h };
    map.window = present.createWindow(
        screen.rcontext.?,
        "wsmap",
        .{ .x = 0, .y = screen.scr_height, .w = map.w, .h = h },
        c.KeyPressMask | c.ButtonPressMask | c.ButtonReleaseMask,
    );
    draw(&map);
    _ = c.XMapRaised(c.dpy, map.window);
    slide(&map, screen.scr_height, screen.scr_height - h);

    choose(&map);

    slide(&map, screen.scr_height - h, screen.scr_height);
    // The pointer enters what is below. That must not change the focus.
    present.ignoreFocusEvents(screen, true);
    _ = c.XUnmapWindow(c.dpy, map.window);
    present.ignoreFocusEvents(screen, false);
    _ = c.XDestroyWindow(c.dpy, map.window);
}

fn slide(map: *Map, from: i32, to: i32) void {
    c.slide_windows(&map.window, 1, 0, from, 0, to);
}

/// Returns when the user has chosen a workspace or does not want to.
fn choose(map: *Map) void {
    _ = c.XGrabKeyboard(c.dpy, map.window, c.False, c.GrabModeAsync, c.GrabModeAsync, c.CurrentTime);
    _ = c.XGrabPointer(c.dpy, map.window, c.True, c.ButtonMotionMask | c.ButtonReleaseMask | c.ButtonPressMask, c.GrabModeAsync, c.GrabModeAsync, map.window, c.None, c.CurrentTime);
    defer {
        _ = c.XUngrabPointer(c.dpy, c.CurrentTime);
        _ = c.XUngrabKeyboard(c.dpy, c.CurrentTime);
    }

    // Changing to another workspace takes no picture meanwhile
    c.w_global.process_workspacemap_event = c.True;
    defer c.w_global.process_workspacemap_event = c.False;
    while (true) {
        var event: c.XEvent = undefined;
        c.WMMaskEvent(c.dpy, c.KeyPressMask | c.KeyReleaseMask | c.ExposureMask | c.PointerMotionMask |
            c.ButtonPressMask | c.ButtonReleaseMask | c.EnterWindowMask | c.FocusChangeMask, &event);
        if (event.type == c.KeyPress) {
            if (closes(&event.xkey)) return;
            if (pageFor(map, &event.xkey)) |page| map.showPage(page);
        } else if (event.type == c.ButtonPress and event.xbutton.window == map.window) {
            switch (event.xbutton.button) {
                c.Button1 => map.pressed = map.workspaceAt(event.xbutton.x, event.xbutton.y),
                6 => map.showPage(map.page - 1),
                7 => map.showPage(map.page + 1),
                else => {},
            }
        } else if (event.type == c.ButtonRelease and event.xbutton.window == map.window) {
            if (event.xbutton.button != c.Button1) continue;
            const pressed = map.pressed orelse continue;
            map.pressed = null;
            if (map.workspaceAt(event.xbutton.x, event.xbutton.y) != pressed) continue;
            return c.wWorkspaceChange(map.screen, pressed);
        } else {
            _ = c.WMHandleEvent(&event);
        }
    }
}

fn closes(key: *c.XKeyEvent) bool {
    if (key.keycode == c.XKeysymToKeycode(c.dpy, c.XK_Escape)) return true;
    const binding = c.wKeyBindings[c.WKBD_WORKSPACEMAP];
    return binding.keycode != 0 and binding.keycode == key.keycode and binding.modifier == key.state & c.w_global.shortcut.modifiers_mask;
}

fn pageFor(map: *const Map, key: *c.XKeyEvent) ?i32 {
    var symbol: c.KeySym = c.NoSymbol;
    _ = c.XLookupString(key, null, 0, &symbol, null);
    return switch (symbol) {
        c.XK_0...c.XK_9 => @intCast(symbol - c.XK_0),
        c.XK_Left => map.page - 1,
        c.XK_Right => map.page + 1,
        else => null,
    };
}

fn draw(map: *const Map) void {
    const screen = map.screen;
    const image = Image.create(@intCast(map.w), @intCast(map.h), .rgba) catch return;
    defer image.release();
    const canvas: Canvas = .init(image);
    const all: Rect = .{ .x = 0, .y = 0, .w = map.w, .h = map.h };
    image.fill(paint.colorOf(screen.gray));
    drawTexture(image, c.wPreferences.wsmbackTexture, all);
    // Pictures behind it may give it a shape
    present.setShape(map.window, image, 250);

    const line: Rect = .{ .x = 0, .y = 0, .w = map.w, .h = line_h };
    drawTexture(image, screen.window_title_texture[c.WS_FOCUSED], line);
    paint.drawFrame(canvas, line);

    var i: i32 = 0;
    while (i < map.count()) : (i += 1) {
        const number = map.page * per_page + i;
        const workspace: *c.WWorkspace = screen.workspaces[@intCast(number)];
        const current = number == screen.current_workspace;
        const place = map.placeOf(i);
        drawPicture(map, canvas, workspace.map, current, place);

        const state: usize = if (current) c.WS_FOCUSED else c.WS_UNFOCUSED;
        const font = fonts.get(screen.info_text_font);
        const label: Rect = .{ .x = place.x, .y = place.y - font.height, .w = place.w, .h = font.height };
        canvas.fill(label, paint.colorOf(screen.gray));
        drawTexture(image, screen.window_title_texture[state], label);
        canvas.clipped(label).text(font, label.x + 4, label.y, paint.textOf(workspace.name), paint.colorOf(screen.window_title_color[state]));
    }
    present.setBackground(screen.rcontext.?, map.window, image);
}

fn drawTexture(image: *Image, texture: ?*c.WTexture, place: Rect) void {
    if (texture == null) return;
    const rendered = c.wTextureRenderImage(texture, place.w, place.h, c.WREL_FLAT) orelse return;
    defer c.RReleaseImage(rendered);
    c.RCopyArea(@ptrCast(image), rendered, 0, 0, @intCast(place.w), @intCast(place.h), place.x, place.y);
}

fn drawPicture(map: *const Map, canvas: Canvas, picture: ?*c.RImage, current: bool, place: Rect) void {
    const screen = map.screen;
    const part = canvas.clipped(place);
    const known = picture orelse {
        // Nobody was there yet
        const texture: ?*const c.WTexture = screen.window_title_texture[c.WS_UNFOCUSED];
        part.fill(place, if (texture) |t| paint.colorOfX(t.any.color) else paint.colorOf(screen.gray));
        const name = c.WMBoldSystemFontOfSize(screen.wmscreen, @divTrunc(place.w, 3));
        defer c.WMReleaseFont(name);
        const font = fonts.get(name);
        const x = place.x + @divTrunc(place.w, 2) - @divTrunc(font.width("?"), 2);
        const y = place.y + @divTrunc(place.h, 2) - @divTrunc(font.height, 2);
        return part.text(font, x, y, "?", paint.black);
    };
    const shown: *c.RImage = c.RCloneImage(known) orelse return;
    defer c.RReleaseImage(shown);
    if (current) {
        const lighter: c.RColor = .{ .red = 0, .green = 0, .blue = 0, .alpha = 160 };
        c.RLightImage(shown, &lighter);
    }
    // The screen may have had another size
    part.fill(place, paint.colorOf(screen.gray));
    part.copy(@ptrCast(shown), place.x + @divTrunc(place.w - shown.width, 2), place.y + @divTrunc(place.h - shown.height, 2));
}
