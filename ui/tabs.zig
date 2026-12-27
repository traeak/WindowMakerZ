//! A box with several pages, and a tab above it for each of them.

const std = @import("std");
const render = @import("render");
const draw = @import("draw.zig");
const Canvas = render.Canvas;
const Color = render.Color;
const Font = render.Font;
const Rect = render.Rect;
const colors = draw.colors;

pub const Tabs = struct {
    font: *Font,
    labels: []const []const u8,

    /// Left of the first one.
    const margin = 8;
    /// Their slanted sides lie above each other.
    const overlap = 10;
    /// Beside the text, on both sides.
    const padding = 15;

    const behind: Color = .{ .red = 0x84, .green = 0x84, .blue = 0x84, .alpha = 255 };
    const behind_edge: Color = .{ .red = 0xd9, .green = 0xd9, .blue = 0xd9, .alpha = 255 };

    fn height(tabs: Tabs) i32 {
        return tabs.font.height + 3;
    }

    /// The space for the widgets of a page.
    pub fn inside(tabs: Tabs, r: Rect) Rect {
        const h = tabs.height();
        return .{ .x = r.x + 1, .y = r.y + h + 1, .w = r.w - 3, .h = r.h - h - 3 };
    }

    fn placeOf(tabs: Tabs, r: Rect, index: usize) Rect {
        var x = r.x + margin;
        for (tabs.labels[0..index]) |label| x += tabs.font.width(label) + 2 * padding - overlap;
        return .{ .x = x, .y = r.y, .w = tabs.font.width(tabs.labels[index]) + 2 * padding, .h = tabs.height() };
    }

    /// The page to which the tab at this point belongs.
    pub fn at(tabs: Tabs, r: Rect, selected: usize, x: i32, y: i32) ?usize {
        // It is above the others
        if (isOn(tabs.placeOf(r, selected), x, y)) return selected;
        for (0..tabs.labels.len) |i| if (isOn(tabs.placeOf(r, i), x, y)) return i;
        return null;
    }

    fn isOn(tab: Rect, x: i32, y: i32) bool {
        const from_top = y - tab.y;
        const from_bottom = tab.h - from_top;
        // How far the edge is away from the end of the lower line
        const edge = if (from_bottom < 0 or from_top < 0)
            return false
        else if (from_bottom <= 3)
            3 - from_bottom
        else if (from_top >= 3)
            3 + @divTrunc((3 - from_top) * 3, 7)
        else
            7 + from_top;
        return x >= tab.x + edge and x <= tab.x + tab.w - edge;
    }

    pub fn paint(tabs: Tabs, canvas: Canvas, r: Rect, selected: usize) void {
        const h = tabs.height();
        const top = canvas.clipped(.{ .x = r.x, .y = r.y, .w = r.w, .h = h });
        var i = tabs.labels.len;
        while (i > 0) {
            i -= 1;
            if (i != selected) paintTab(top, tabs.placeOf(r, i), false);
        }
        const front = tabs.placeOf(r, selected);
        paintTab(top, front, true);
        const line = r.y + h - 1;
        top.line(r.x, line, front.x, line, colors.white);
        top.line(front.x + front.w, line, r.x + r.w - 1, line, colors.white);
        for (tabs.labels, 0..) |label, k| top.text(tabs.font, tabs.placeOf(r, k).x + padding, r.y + 2, label, colors.black);

        // The box, whose upper edge is the line
        const right = r.x + r.w - 1;
        const bottom = r.y + r.h - 1;
        canvas.line(r.x, line, r.x, bottom, colors.white);
        canvas.line(r.x, bottom, right, bottom, colors.black);
        canvas.line(r.x + 1, bottom - 1, right - 1, bottom - 1, colors.dark_gray);
        canvas.line(right, line, right, bottom, colors.black);
        canvas.line(right - 1, line + 1, right - 1, bottom - 1, colors.dark_gray);
    }

    fn paintTab(canvas: Canvas, tab: Rect, selected: bool) void {
        const right = tab.x + tab.w;
        const bottom = tab.y + tab.h;
        const lower: i32 = if (selected) 0 else 1;
        const points = [_][2]i32{
            .{ tab.x + lower, bottom - lower },
            .{ tab.x + 3, bottom - 3 },
            .{ tab.x + 7, tab.y + 3 },
            .{ tab.x + 10, tab.y },
            .{ right - 10, tab.y },
            .{ right - 7, tab.y + 3 },
            .{ right - 3, bottom - 3 },
            .{ right - lower, bottom - lower },
        };
        canvas.convex(&points, if (selected) colors.gray else behind);
        const light = if (selected) colors.white else behind_edge;
        const edges = [_]Color{ light, light, light, light, colors.dark_gray, colors.black, colors.black, if (selected) colors.gray else colors.white };
        for (points, edges, 0..) |from, color, i| {
            const to = points[(i + 1) % points.len];
            // In the direction in which WINGs draws the last one, too
            if (i + 1 < points.len) canvas.line(from[0], from[1], to[0], to[1], color) else canvas.line(to[0], to[1], from[0], from[1], color);
        }
    }
};

const testing = std.testing;

test Tabs {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    const tabs: Tabs = .{ .font = font, .labels = &.{ "One", "Two", "Three" } };
    const r: Rect = .{ .x = 5, .y = 7, .w = 300, .h = 100 };
    const middle = r.y + @divTrunc(tabs.height(), 2);
    for (0..3) |i| {
        const place = tabs.placeOf(r, i);
        for (0..3) |selected| try testing.expectEqual(i, tabs.at(r, selected, place.x + @divTrunc(place.w, 2), middle));
    }
    // The one in front gets the space that belongs to two of them
    const second = tabs.placeOf(r, 1);
    try testing.expectEqual(0, tabs.at(r, 0, second.x + 5, middle));
    try testing.expectEqual(1, tabs.at(r, 1, second.x + 5, middle));
    try testing.expectEqual(null, tabs.at(r, 0, r.x + 2, middle));
    try testing.expectEqual(null, tabs.at(r, 0, r.x + 299, middle));
    try testing.expectEqual(null, tabs.at(r, 0, second.x, r.y + 60));
    // The space inside ends where the box does
    const inside = tabs.inside(r);
    try testing.expectEqual(r.y + r.h - 2, inside.y + inside.h);
}
