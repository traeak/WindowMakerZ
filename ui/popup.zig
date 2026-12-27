//! A button that shows what is chosen, and a list with all choices while the mouse
//! holds it. With a title it is a menu: the list is below it, and nothing stays chosen.

const render = @import("render");
const draw = @import("draw.zig");
const pictures = @import("pictures.zig");
const Canvas = render.Canvas;
const Font = render.Font;
const Image = render.Image;
const Rect = render.Rect;
const colors = draw.colors;

pub const PopUp = struct {
    font: *Font,
    items: []Item,
    selected: usize = 0,
    /// What the button shows instead of the choice.
    title: ?[]const u8 = null,

    pub const Item = struct { text: []const u8, enabled: bool = true };

    pub fn paint(popup: PopUp, canvas: Canvas, r: Rect, enabled: bool) void {
        if (popup.title) |title| {
            popup.paintItem(canvas, r, title, enabled, &pictures.pull_down);
        } else {
            popup.paintItem(canvas, r, popup.items[popup.selected].text, enabled, &pictures.pop_up);
        }
    }

    fn paintItem(popup: PopUp, canvas: Canvas, r: Rect, text: []const u8, enabled: bool, with_picture: ?*const pictures.Picture) void {
        draw.drawRelief(canvas, r, .raised);
        const y = r.y + @divTrunc(r.h - popup.font.height, 2);
        canvas.clipped(r).text(popup.font, r.x + 6, y, text, if (enabled) colors.black else colors.dark_gray);
        if (with_picture) |picture| picture.draw(canvas, r.x + r.w - picture.width() - 4, r.y + @divTrunc(r.h - picture.height(), 2));
    }

    /// The next one that can be chosen in this direction.
    pub fn neighbour(popup: PopUp, up: bool) ?usize {
        if (popup.title != null) return null;
        var i = popup.selected;
        while (if (up) i > 0 else i + 1 < popup.items.len) {
            if (up) i -= 1 else i += 1;
            if (popup.items[i].enabled) return i;
        }
        return null;
    }
};

/// The list. It can be larger than the panel, so it has an image of its own.
pub const Menu = struct {
    popup: *const PopUp,
    image: *Image,
    /// Relative to the panel.
    place: Rect,
    highlighted: ?usize,
    /// Where it was the last time, relative to the panel.
    mouse: ?[2]i32 = null,
    /// It goes on moving while the mouse rests.
    scrolls: bool = false,

    /// The choice that is valid now is above the button, unless this has a title.
    pub fn open(popup: *const PopUp, button: Rect) error{OutOfMemory}!Menu {
        const n: i32 = @intCast(popup.items.len);
        const above: i32 = if (popup.title != null) -1 else @intCast(popup.selected);
        const place: Rect = .{ .x = button.x, .y = button.y - above * button.h, .w = button.w, .h = n * button.h };
        var menu: Menu = .{
            .popup = popup,
            .image = try Image.create(@intCast(place.w), @intCast(place.h), .rgb),
            .place = place,
            .highlighted = if (popup.title != null) null else popup.selected,
        };
        for (0..popup.items.len) |i| _ = menu.paint(i);
        return menu;
    }

    pub fn close(menu: Menu) void {
        menu.image.release();
    }

    fn itemPlace(menu: Menu, index: usize) Rect {
        const h = @divExact(menu.place.h, @as(i32, @intCast(menu.popup.items.len)));
        return .{ .x = 0, .y = @as(i32, @intCast(index)) * h, .w = menu.place.w, .h = h };
    }

    /// Returns the part of the image.
    fn paint(menu: *Menu, index: usize) Rect {
        const r = menu.itemPlace(index);
        const canvas: Canvas = .init(menu.image);
        const item = menu.popup.items[index];
        canvas.fill(r, if (menu.highlighted == index and item.enabled) colors.white else colors.gray);
        const is_chosen = menu.popup.title == null and index == menu.popup.selected;
        menu.popup.paintItem(canvas, r, item.text, item.enabled, if (is_chosen) &pictures.pop_up else null);
        return r;
    }

    /// The point is relative to the panel. Returns the parts that have changed.
    pub fn move(menu: *Menu, x: i32, y: i32) [2]?Rect {
        menu.mouse = .{ x, y };
        const h = @divExact(menu.place.h, @as(i32, @intCast(menu.popup.items.len)));
        const now: ?usize = if (menu.place.contains(x, y)) @intCast(@divTrunc(y - menu.place.y, h)) else null;
        const old = menu.highlighted;
        if (now == old) return .{ null, null };
        menu.highlighted = now;
        return .{ if (old) |i| menu.paint(i) else null, if (now) |i| menu.paint(i) else null };
    }
};
