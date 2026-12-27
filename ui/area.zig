//! A space for widgets that are higher together than it is, with a scroller at the left.

const std = @import("std");
const render = @import("render");
const draw = @import("draw.zig");
const scroller_zig = @import("scroller.zig");
const Canvas = render.Canvas;
const Rect = render.Rect;

pub const Area = struct {
    /// How high the contents are.
    h: i32,
    /// How much of them is above the visible part.
    offset: i32 = 0,
    scroller: scroller_zig.Scroller = .{},

    /// Where the contents are visible.
    pub fn viewport(r: Rect) Rect {
        return .{ .x = r.x + scroller_zig.width + 2, .y = r.y + 2, .w = r.w - scroller_zig.width - 3, .h = r.h - 3 };
    }

    fn bar(r: Rect) Rect {
        return .{ .x = r.x + 1, .y = r.y + 1, .w = scroller_zig.width, .h = r.h - 2 };
    }

    pub fn range(area: Area, r: Rect) scroller_zig.Range {
        return .{ .first = area.offset, .shown = viewport(r).h, .total = area.h };
    }

    /// The nearest offset that is possible.
    pub fn limit(area: Area, r: Rect, offset: i32) i32 {
        return @max(0, @min(offset, area.range(r).last()));
    }

    /// These return the new offset, if it changes.
    pub fn press(area: *Area, r: Rect, x: i32, y: i32, other_button: bool) ?i32 {
        if (!bar(r).contains(x, y)) return null;
        return area.take(r, area.scroller.press(bar(r), area.range(r), x, y, other_button) orelse return null);
    }

    pub fn drag(area: *Area, r: Rect, x: i32, y: i32) ?i32 {
        return area.scroller.drag(bar(r), area.range(r), x, y);
    }

    pub fn tick(area: *Area, r: Rect) ?i32 {
        return area.take(r, area.scroller.tick() orelse return null);
    }

    pub const WheelStep = enum { some, pixel, page };

    pub fn wheel(area: *Area, r: Rect, up: bool, step: WheelStep) i32 {
        const h = viewport(r).h;
        const amount: i32 = switch (step) {
            .some => @max(1, @divTrunc(h, 3)),
            .pixel => 1,
            .page => h,
        };
        return area.move(r, if (up) -amount else amount);
    }

    const line: i32 = 4;

    fn take(area: *Area, r: Rect, step: scroller_zig.Step) i32 {
        const page = viewport(r).h;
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
        draw.drawRelief(canvas, r, .sunken);
        area.scroller.paint(canvas, bar(r), area.range(r));
    }
};

const testing = std.testing;

test Area {
    const r: Rect = .{ .x = 10, .y = 10, .w = 200, .h = 103 };
    var area: Area = .{ .h = 350 };
    try testing.expectEqual(100, Area.viewport(r).h);
    try testing.expectEqual(null, area.press(r, 100, 50, false));

    // The wheel
    try testing.expectEqual(33, area.wheel(r, false, .some));
    try testing.expectEqual(1, area.wheel(r, false, .pixel));
    try testing.expectEqual(0, area.wheel(r, true, .page));
    area.offset = 200;
    try testing.expectEqual(250, area.wheel(r, false, .page));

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
    try testing.expectEqual(10, area.scroller.knob(Area.bar(r), area.range(r)).?.y);
    try testing.expectEqual(null, area.press(r, 20, r.y + 5 + 10, false));
    try testing.expectEqual(250, area.drag(r, 20, 1000));
    try testing.expectEqual(0, area.drag(r, 20, -1000));

    // Nothing to do if everything is visible
    area = .{ .h = 60 };
    try testing.expectEqual(null, area.press(r, 20, down, false));
    try testing.expectEqual(0, area.wheel(r, false, .some));
}
