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
    edge: Edge = .around,
    /// It only stops at multiples of this.
    unit: i32 = 1,
    scroller: scroller_zig.Scroller = .{},

    const thickness = scroller_zig.width;

    /// What has one: everything together, only the scroller, or nothing.
    pub const Edge = enum { around, scroller, none };

    /// Where the contents are visible.
    pub fn viewport(area: Area, r: Rect) Rect {
        const inside: Rect = if (area.edge == .around) .{ .x = r.x + 2, .y = r.y + 2, .w = r.w - 3, .h = r.h - 3 } else r;
        const used = area.scrollerSpace();
        if (area.scroller.horizontal) return .{ .x = inside.x, .y = inside.y, .w = inside.w, .h = inside.h - used };
        return .{ .x = inside.x + used, .y = inside.y, .w = inside.w - used, .h = inside.h };
    }

    /// By the scroller, with an edge that only it has.
    fn scrollerSpace(area: Area) i32 {
        return if (area.edge == .scroller) thickness + 2 else thickness;
    }

    fn bar(area: Area, r: Rect) Rect {
        const inside: Rect = if (area.edge != .none) .{ .x = r.x + 1, .y = r.y + 1, .w = r.w - 2, .h = r.h - 2 } else r;
        if (area.scroller.horizontal) return .{ .x = inside.x, .y = inside.y + inside.h - thickness, .w = inside.w, .h = thickness };
        return .{ .x = inside.x, .y = inside.y, .w = thickness, .h = inside.h };
    }

    /// How much of the length is visible.
    fn shown(area: Area, r: Rect) i32 {
        const visible = area.viewport(r);
        return if (area.scroller.horizontal) visible.w else visible.h;
    }

    /// In units. The last one may have no space behind it.
    pub fn range(area: Area, r: Rect) scroller_zig.Range {
        const half = @divTrunc(area.unit, 2);
        return .{
            .first = @divTrunc(area.offset, area.unit),
            .shown = @divTrunc(area.shown(r) + half, area.unit),
            .total = @divTrunc(area.length + half, area.unit),
        };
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
        return @max(0, @min(offset, area.range(r).last() * area.unit));
    }

    /// These return the new offset, if it changes.
    pub fn press(area: *Area, r: Rect, x: i32, y: i32, other_button: bool) ?i32 {
        if (!area.bar(r).contains(x, y)) return null;
        return area.take(r, area.scroller.press(area.bar(r), area.range(r), x, y, other_button) orelse return null);
    }

    pub fn drag(area: *Area, r: Rect, x: i32, y: i32) ?i32 {
        return (area.scroller.drag(area.bar(r), area.range(r), x, y) orelse return null) * area.unit;
    }

    pub fn tick(area: *Area, r: Rect) ?i32 {
        return area.take(r, area.scroller.tick() orelse return null);
    }

    pub const WheelStep = enum { some, little, page };

    /// One that scrolls sideways only does so while the mouse is above the scroller, and then to the right
    /// if the wheel turns up.
    pub fn wheel(area: *Area, r: Rect, x: i32, y: i32, up: bool, step: WheelStep) i32 {
        const sideways = area.scroller.horizontal;
        if (!area.takesWheel(r, x, y)) return area.offset;
        const page = area.pageSize(r);
        const amount: i32 = switch (step) {
            .some => if (area.unit > 1) page else @max(1, @divTrunc(page, 3)),
            .little => if (sideways) area.lineSize() else 1,
            .page => page,
        };
        return area.move(r, if (up != sideways) -amount else amount);
    }

    /// Else it is for the widget there.
    pub fn takesWheel(area: Area, r: Rect, x: i32, y: i32) bool {
        return !area.scroller.horizontal or area.bar(r).contains(x, y);
    }

    fn lineSize(area: Area) i32 {
        return if (area.unit > 1) area.unit else 4;
    }

    fn pageSize(area: Area, r: Rect) i32 {
        return area.range(r).shown * area.unit;
    }

    fn take(area: *Area, r: Rect, step: scroller_zig.Step) i32 {
        const line = area.lineSize();
        const page = area.pageSize(r);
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
        const place = area.bar(r);
        switch (area.edge) {
            .around => draw.drawRelief(canvas, r, .sunken),
            .scroller => draw.drawRelief(canvas, .{ .x = place.x - 1, .y = place.y - 1, .w = place.w + 2, .h = place.h + 2 }, .sunken),
            .none => {},
        }
        area.scroller.paint(canvas, place, area.range(r));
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

    area.edge = .none;
    try testing.expectEqual(Rect{ .x = 30, .y = 10, .w = 180, .h = 103 }, area.viewport(r));
    area.edge = .around;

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

test "units" {
    // Four columns of 156 with spaces between them, two of them visible
    const r: Rect = .{ .x = 7, .y = 72, .w = 316, .h = 200 };
    var area: Area = .{ .length = 4 * 160 - 4, .edge = .scroller, .unit = 160, .scroller = .{ .horizontal = true } };
    try testing.expectEqual(Rect{ .x = 7, .y = 72, .w = 316, .h = 178 }, area.viewport(r));
    try testing.expectEqual(Rect{ .x = 8, .y = 251, .w = 314, .h = 20 }, area.bar(r));
    try testing.expectEqual(scroller_zig.Range{ .first = 0, .shown = 2, .total = 4 }, area.range(r));
    try testing.expect(!area.takesWheel(r, 60, 100));
    try testing.expect(area.takesWheel(r, 60, 260));

    // The arrows are at the left
    try testing.expectEqual(160, area.press(r, 35, 260, false));
    area.scroller.release();
    try testing.expectEqual(320, area.press(r, 35, 260, true));
    try testing.expectEqual(320, area.wheel(r, 60, 260, true, .some));
    area.offset = 320;
    try testing.expectEqual(160, area.wheel(r, 60, 260, false, .little));
    try testing.expectEqual(160, area.press(r, 18, 260, false));
    area.scroller.release();

    // The knob goes to the nearest one before it
    const knob = area.scroller.knob(area.bar(r), area.range(r)).?;
    const left = 8 + 2 + 34;
    try testing.expectEqual(null, area.press(r, left + knob.y + 5, 260, false));
    try testing.expectEqual(160, area.drag(r, left + 5 + @divTrunc(knob.slot - knob.h, 2) + 3, 260));
    try testing.expectEqual(0, area.drag(r, 0, 260));

    area.length = 316;
    try testing.expectEqual(null, area.press(r, 35, 260, false));
}
