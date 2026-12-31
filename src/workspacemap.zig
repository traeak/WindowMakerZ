//! The workspace map: small pictures of the workspaces at the lower edge of the
//! screen, to choose one of them. If every monitor has its own workspaces, it is on the
//! monitor where the user is, with those of this monitor.

const std = @import("std");
const common = @import("common.zig");
const events = @import("x11/events.zig");
const c = common.c;
const fonts = @import("fonts.zig");
const framewin = @import("framewin.zig");
const geometry = @import("geometry.zig");
const global = @import("global.zig");
const paint = @import("paint.zig");
const input = @import("x11/input.zig");
const keybindings = @import("keybindings.zig");
const keyboard = @import("x11/keyboard.zig");
const preferences = @import("preferences.zig");
const present = @import("x11/present.zig");
const screens = @import("screen.zig");
const slide_zig = @import("slide.zig");
const textures = @import("texture.zig");
const workspaces = @import("workspace.zig");
const workspacesets = @import("workspacesets.zig");
const xinerama = @import("xinerama.zig");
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
    screen: *screens.Screen,
    set: *const workspacesets.Set,
    /// What the pictures show.
    area: geometry.Rect,
    window: c.Window = c.None,
    w: i32,
    h: i32,
    page: i32 = 0,
    /// The place in the set of the workspace where the button was pressed.
    pressed: ?i32 = null,

    /// On all pages.
    fn total(map: *const Map) i32 {
        const first = workspaces.firstOf(map.screen, map.set) orelse return 0;
        return workspaces.countOf(map.screen, first);
    }

    fn count(map: *const Map) i32 {
        return std.math.clamp(map.total() - map.page * per_page, 0, per_page);
    }

    /// Null if it is gone.
    fn numberOf(map: *const Map, position: i32) ?c_int {
        return workspaces.atPosition(map.screen, workspaces.firstOf(map.screen, map.set) orelse return null, position);
    }

    /// Where the picture is. The name is above.
    fn placeOf(map: *const Map, index: i32) Rect {
        const w, const h = pictureSize(map.area);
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
        if (page < 0 or page == map.page or page * per_page >= map.total()) return;
        map.page = page;
        map.pressed = null;
        draw(map);
    }
};

fn nameHeight(screen: *screens.Screen) i32 {
    return screen.info_text_font.?.height;
}

fn pictureSize(area: geometry.Rect) struct { i32, i32 } {
    return .{ @divTrunc(@as(i32, @intCast(area.size.width)), ratio), @divTrunc(@as(i32, @intCast(area.size.height)), ratio) };
}

/// Keeps a picture of the visible workspace.
pub fn wWorkspaceMapUpdate(screen: *screens.Screen, set: *const workspacesets.Set) void {
    const area = workspacesets.areaOf(screen, set);
    const image = present.wGrabArea(screen, screen.root_win, area.pos.x, area.pos.y, @intCast(area.size.width), @intCast(area.size.height)) orelse return;
    defer c.RReleaseImage(image);
    const w, const h = pictureSize(area);
    const small = c.RSmoothScaleImage(image, @intCast(w), @intCast(h)) orelse return;
    const workspace = workspaces.at(screen, set.current);
    c.RReleaseImage(workspace.map);
    workspace.map = small;
}

pub fn StartWorkspaceMap(screen: *screens.Screen) void {
    if (screen.workspaceCount() == 0) return;
    // Before the map covers a part of it
    const set = screen.active_set.?;
    wWorkspaceMapUpdate(screen, set);

    const area = workspacesets.areaOf(screen, set);
    var map: Map = .{ .screen = screen, .set = set, .area = area, .w = @intCast(area.size.width), .h = undefined };
    const rows: i32 = if (map.total() > per_row) 2 else 1;
    const h = line_h + nameHeight(screen) + rows * (pictureSize(area)[1] + 2 * separator);
    map.h = h;
    const bottom = area.pos.y + @as(i32, @intCast(area.size.height));
    // From below the screen, but not across another monitor
    const start = if (isFree(screen, .{ .x = area.pos.x, .y = bottom, .w = map.w, .h = h })) bottom else bottom - h;
    map.window = present.createWindow(
        screen.rcontext.?,
        "wsmap",
        .{ .x = area.pos.x, .y = start, .w = map.w, .h = h },
        c.KeyPressMask | c.ButtonPressMask | c.ButtonReleaseMask,
    );
    draw(&map);
    present.raise(map.window);
    slide(&map, start, bottom - h);

    choose(&map);

    slide(&map, bottom - h, start);
    // The pointer enters what is below. That must not change the focus.
    present.ignoreFocusEvents(screen, true);
    present.wHidePopup(map.window);
    present.ignoreFocusEvents(screen, false);
    present.wDestroyPopup(map.window);
}

fn slide(map: *Map, from: i32, to: i32) void {
    slide_zig.slide_window(map.window, map.area.pos.x, from, map.area.pos.x, to);
}

/// Whether no monitor is there.
fn isFree(screen: *const screens.Screen, place: Rect) bool {
    for (xinerama.known(screen)) |other| {
        const w: i32 = @intCast(other.size.width);
        const h: i32 = @intCast(other.size.height);
        if (other.pos.x < place.x + place.w and place.x < other.pos.x + w and
            other.pos.y < place.y + place.h and place.y < other.pos.y + h) return false;
    }
    return true;
}

/// Returns when the user has chosen a workspace or does not want to.
fn choose(map: *Map) void {
    input.wGrabKeyboard(map.window, false);
    input.grabPointerInside(map.window);
    defer {
        input.wUngrabPointer();
        input.wUngrabKeyboard();
    }

    // Changing to another workspace takes no picture meanwhile
    global.process_workspacemap_event = true;
    defer global.process_workspacemap_event = false;
    while (true) {
        var event: events.Event = undefined;
        events.wWaitForEvent(c.KeyPressMask | c.KeyReleaseMask | c.ExposureMask | c.PointerMotionMask |
            c.ButtonPressMask | c.ButtonReleaseMask | c.EnterWindowMask | c.FocusChangeMask, &event);
        if (event.type == c.KeyPress) {
            if (closes(&event)) return;
            if (pageFor(map, &event)) |page| map.showPage(page);
        } else if (event.type == c.ButtonPress and event.window == map.window) {
            switch (event.button) {
                c.Button1 => map.pressed = map.workspaceAt(event.x, event.y),
                6 => map.showPage(map.page - 1),
                7 => map.showPage(map.page + 1),
                else => {},
            }
        } else if (event.type == c.ButtonRelease and event.window == map.window) {
            if (event.button != c.Button1) continue;
            const pressed = map.pressed orelse continue;
            map.pressed = null;
            if (map.workspaceAt(event.x, event.y) != pressed) continue;
            return workspaces.wWorkspaceChange(map.screen, map.numberOf(pressed) orelse return);
        } else {
            events.wHandleEvent(&event);
        }
    }
}

fn closes(key: *events.Event) bool {
    if (key.keycode == keyboard.wKeycodeOf(c.XK_Escape)) return true;
    const binding = keybindings.bindings[keybindings.workspace_map];
    return binding.first.code != 0 and binding.first.code == key.keycode and binding.first.modifiers == key.state & global.shortcut.modifiers_mask;
}

fn pageFor(map: *const Map, key: *events.Event) ?i32 {
    const symbol = keyboard.wKeysymTyped(key);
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
    image.fill(paint.gray(screen));
    drawTexture(image, preferences.workspace_map_back, all);
    // Pictures behind it may give it a shape
    present.setShape(map.window, image, 250);

    const line: Rect = .{ .x = 0, .y = 0, .w = map.w, .h = line_h };
    drawTexture(image, screen.window_title_texture[framewin.Look.focused.index()], line);
    paint.drawFrame(canvas, line);

    var i: i32 = 0;
    while (i < map.count()) : (i += 1) {
        const number = map.numberOf(map.page * per_page + i) orelse break;
        const workspace = workspaces.at(screen, number);
        const current = number == map.set.current;
        const place = map.placeOf(i);
        drawPicture(map, canvas, workspace.map, current, place);

        const look: framewin.Look = if (current) .focused else .unfocused;
        const font = screen.info_text_font.?;
        const label: Rect = .{ .x = place.x, .y = place.y - font.height, .w = place.w, .h = font.height };
        canvas.fill(label, paint.gray(screen));
        drawTexture(image, screen.window_title_texture[look.index()], label);
        canvas.clipped(label).text(font, label.x + 4, label.y, paint.textOf(workspace.name), paint.colorOf(screen.window_title_color[look.index()]));
    }
    present.setBackground(screen.rcontext.?, map.window, image);
}

fn drawTexture(image: *Image, texture: ?*textures.Texture, place: Rect) void {
    const rendered = textures.wTextureRenderImage(texture orelse return, place.w, place.h, .flat) orelse return;
    defer c.RReleaseImage(rendered);
    c.RCopyArea(@ptrCast(image), rendered, 0, 0, @intCast(place.w), @intCast(place.h), place.x, place.y);
}

fn drawPicture(map: *const Map, canvas: Canvas, picture: ?*c.RImage, current: bool, place: Rect) void {
    const screen = map.screen;
    const part = canvas.clipped(place);
    const known = picture orelse {
        // Nobody was there yet
        const texture = screen.window_title_texture[framewin.Look.unfocused.index()];
        part.fill(place, if (texture) |t| paint.colorOf(t.color) else paint.gray(screen));
        const font = fonts.system(.bold, @divTrunc(place.w, 3));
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
    part.fill(place, paint.gray(screen));
    part.copy(@ptrCast(shown), place.x + @divTrunc(place.w - shown.width, 2), place.y + @divTrunc(place.h - shown.height, 2));
}
