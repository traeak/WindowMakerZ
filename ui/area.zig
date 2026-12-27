//! A space for widgets that need more of it together than there is. The scroller is at the left, or below
//! them if they are beside each other.

const std = @import("std");
const render = @import("render");
const draw = @import("draw.zig");
const scroller_zig = @import("scroller.zig");
const Canvas = render.Canvas;
const Rect = render.Rect;

pub const Area = struct {
    /// How high the contents are, or how wide if it scrolls sideways.
    length: i32,
    /// How much of them is above the visible part, or at the left of it.
    offset: i32 = 0,
    /// Otherwise the contents and the scroller take the whole place.
    has_edge: bool = true,
    scroller: scroller_zig.Scroller = .{},

    const thickness = scroller_zig.width;

    /// Where the contents are visible.
    pub fn viewport(area: Area, r: Rect) Rect {
        const inside: Rect = if (area.has_edge) .{ .x = r.x + 2, .y = r.y + 2, .w = r.w - 3, .h = r.h - 3 } else r;
        if (area.scroller.horizontal) return .{ .x = inside.x, .y = inside.y, .w = inside.w, .h = inside.h - thickness };
        return .{ .x = inside.x + thickness, .y = inside.y, .w = inside.w - thickness, .h = inside.h };
    }

    fn bar(area: Area, r: Rect) Rect {
        const inside: Rect = if (area.has_edge) .{ .x = r.x + 1, .y = r.y + 1, .w = r.w - 2, .h = r.h - 2 } else r;
        if (area.scroller.horizontal) return .{ .x = inside.x, .y = inside.y + inside.h - thickness, .w = inside.w, .h = thickness };
        return .{ .x = inside.x, .y = inside.y, .w = thickness, .h = inside.h };
    }

    /// How much of the length is visible.
    fn shown(area: Area, r: Rect) i32 {
        const visible = area.viewport(r);
        return if (area.scroller.horizontal) visible.w else visible.h;
    }

    pub fn range(area: Area, r: Rect) scroller_zig.Range {
        return .{ .first = area.offset, .shown = area.shown(r), .total = area.length };
    }

    /// Where something is after a step of this size to the end.
    pub fn moved(area: Area, place: Rect, distance: i32) Rect {
        var result = place;
        if (area.scroller.horizontal) result.x -= distance else result.y -= distance;
        return result;
    }

    /// The offset that is nearest to the current one of those that show the place.
    pub fn revealing(area: Area, r: Rect, place: Rect) i32 {
        const visible = area.viewport(r);
        const before, const after = if (area.scroller.horizontal)
            .{ visible.x - place.x, place.x + place.w - visible.x - visible.w }
        else
            .{ visible.y - place.y, place.y + place.h - visible.y - visible.h };
        if (before <= 0 and after <= 0) return area.offset;
        return area.limit(r, area.offset + if (before > 0) -before else after);
    }

    /// The nearest offset that is possible.
    fn limit(area: Area, r: Rect, offset: i32) i32 {
        return @max(0, @min(offset, area.range(r).last()));
    }

    /// These return the new offset, if it changes.
    pub fn press(area: *Area, r: Rect, x: i32, y: i32, other_button: bool) ?i32 {
        if (!area.bar(r).contains(x, y)) return null;
        return area.take(r, area.scroller.press(area.bar(r), area.range(r), x, y, other_button) orelse return null);
    }

    pub fn drag(area: *Area, r: Rect, x: i32, y: i32) ?i32 {
        return area.scroller.drag(area.bar(r), area.range(r), x, y);
    }

    pub fn tick(area: *Area, r: Rect) ?i32 {
        return area.take(r, area.scroller.tick() orelse return null);
    }

    pub const WheelStep = enum { some, little, page };

    /// One that scrolls sideways only does so while the mouse is above the scroller, and then to the right
    /// if the wheel turns up.
    pub fn wheel(area: *Area, r: Rect, x: i32, y: i32, up: bool, step: WheelStep) i32 {
        const sideways = area.scroller.horizontal;
        if (sideways and !area.bar(r).contains(x, y)) return area.offset;
        const page = area.shown(r);
        const amount: i32 = switch (step) {
            .some => @max(1, @divTrunc(page, 3)),
            .little => if (sideways) line else 1,
            .page => page,
        };
        return area.move(r, if (up != sideways) -amount else amount);
    }

    const line: i32 = 4;

    fn take(area: *Area, r: Rect, step: scroller_zig.Step) i32 {
        const page = area.shown(r);
        return area.move(r, switch (step) {
            .back => -line,
            .forward => line,
            .page_back => -page,
            .page_forward => page,
        });
    }

    fn move(area: *Area, r: Rect, distance: i32) i32 {
        area.scroller.position = null;
        return area.limit(r, area.offset + distance);
    }

    /// Without the contents.
    pub fn paint(area: Area, canvas: Canvas, r: Rect) void {
        if (area.has_edge) draw.drawRelief(canvas, r, .sunken);
        area.scroller.paint(canvas, area.bar(r), area.range(r));
    }
};

const testing = std.testing;

test Area {
    const r: Rect = .{ .x = 10, .y = 10, .w = 200, .h = 103 };
    var area: Area = .{ .length = 350 };
    try testing.expectEqual(100, area.viewport(r).h);
    try testing.expectEqual(null, area.press(r, 100, 50, false));

    // The wheel
    try testing.expectEqual(33, area.wheel(r, 100, 50, false, .some));
    try testing.expectEqual(1, area.wheel(r, 100, 50, false, .little));
    try testing.expectEqual(0, area.wheel(r, 100, 50, true, .page));
    area.offset = 200;
    try testing.expectEqual(250, area.wheel(r, 100, 50, false, .page));

    // The arrows, which are the last 34 pixels
    const down = r.y + r.h - 8;
    try testing.expectEqual(204, area.press(r, 20, down, false));
    try testing.expectEqual(200, area.scroller.delay());
    try testing.expectEqual(204, area.tick(r));
    try testing.expectEqual(40, area.scroller.delay());
    // From one to the other, and away
    try testing.expectEqual(null, area.drag(r, 20, down - 17));
    try testing.expectEqual(196, area.tick(r));
    try testing.expectEqual(null, area.drag(r, 100, down - 17));
    try testing.expectEqual(null, area.tick(r));
    area.scroller.release();
    try testing.expectEqual(100, area.press(r, 20, down - 17, true));
    try testing.expectEqual(null, area.scroller.delay());

    // The knob stays where the mouse leaves it
    area.offset = 0;
    try testing.expectEqual(null, area.press(r, 20, r.y + 5, false));
    area.offset = area.drag(r, 20, r.y + 5 + 10).?;
    area.scroller.release();
    try testing.expectEqual(10, area.scroller.knob(area.bar(r), area.range(r)).?.y);
    try testing.expectEqual(null, area.press(r, 20, r.y + 5 + 10, false));
    try testing.expectEqual(250, area.drag(r, 20, 1000));
    try testing.expectEqual(0, area.drag(r, 20, -1000));

    area.has_edge = false;
    try testing.expectEqual(Rect{ .x = 30, .y = 10, .w = 180, .h = 103 }, area.viewport(r));
    area.has_edge = true;

    // Nothing to do if everything is visible
    area = .{ .length = 60 };
    try testing.expectEqual(null, area.press(r, 20, down, false));
    try testing.expectEqual(0, area.wheel(r, 100, 50, false, .some));
}

test "sideways" {
    const r: Rect = .{ .x = 10, .y = 10, .w = 500, .h = 87 };
    var area: Area = .{ .length = 1024, .scroller = .{ .horizontal = true, .has_arrows = false } };
    try testing.expectEqual(Rect{ .x = 12, .y = 12, .w = 497, .h = 64 }, area.viewport(r));
    try testing.expectEqual(Rect{ .x = 11, .y = 76, .w = 498, .h = 20 }, area.bar(r));
    const last = 1024 - 497;

    // There is only the knob, and what is at its sides
    try testing.expectEqual(null, area.press(r, 100, 40, false));
    try testing.expectEqual(497, area.press(r, 500, 85, false));
    area.offset = 497;
    try testing.expectEqual(0, area.press(r, 13, 85, false));
    area.offset = 0;
    try testing.expectEqual(null, area.press(r, 13, 85, false));
    try testing.expectEqual(null, area.scroller.delay());
    try testing.expectEqual(last, area.drag(r, 1000, 85));
    area.scroller.release();

    try testing.expectEqual(0, area.wheel(r, 100, 40, true, .page));
    try testing.expectEqual(165, area.wheel(r, 100, 85, true, .some));
    try testing.expectEqual(4, area.wheel(r, 100, 85, true, .little));
    try testing.expectEqual(0, area.wheel(r, 100, 85, false, .page));

    const place: Rect = .{ .x = 12 + 600, .y = 12, .w = 64, .h = 64 };
    try testing.expectEqual(600 + 64 - 497, area.revealing(r, place));
    try testing.expectEqual(Rect{ .x = 512, .y = 12, .w = 64, .h = 64 }, area.moved(place, 100));
}
