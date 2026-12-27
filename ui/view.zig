//! Shows an image, or the part of it for which there is space. The scrollers are at the left and below.

const render = @import("render");
const draw = @import("draw.zig");
const scroller_zig = @import("scroller.zig");
const Canvas = render.Canvas;
const Image = render.Image;
const Rect = render.Rect;
const Scroller = scroller_zig.Scroller;
const Step = @import("list.zig").List.Step;

pub const View = struct {
    /// The view keeps it.
    image: ?*Image = null,
    /// How much is outside at the left and at the top.
    offset: [2]i32 = .{ 0, 0 },
    /// One for each direction.
    scrollers: [2]Scroller = .{ .{ .horizontal = true }, .{} },
    /// The one that the mouse has.
    held: ?Direction = null,

    const Direction = enum(u1) { across, down };
    const thickness = scroller_zig.width;

    fn viewport(r: Rect) Rect {
        return .{ .x = r.x + thickness + 2, .y = r.y + 2, .w = r.w - thickness - 3, .h = r.h - thickness - 3 };
    }

    fn bar(r: Rect, direction: Direction) Rect {
        return switch (direction) {
            .across => .{ .x = r.x + thickness, .y = r.y + r.h - thickness - 1, .w = r.w - thickness - 1, .h = thickness },
            .down => .{ .x = r.x + 1, .y = r.y + 1, .w = thickness, .h = r.h - 2 },
        };
    }

    fn rangeOf(image: ?*const Image, r: Rect, direction: Direction, offset: i32) scroller_zig.Range {
        const visible = viewport(r);
        return switch (direction) {
            .across => .{ .first = offset, .shown = visible.w, .total = if (image) |shown| shown.width else 1 },
            .down => .{ .first = offset, .shown = visible.h, .total = if (image) |shown| shown.height else 1 },
        };
    }

    fn range(view: View, r: Rect, direction: Direction) scroller_zig.Range {
        return rangeOf(view.image, r, direction, view.offset[@backingInt(direction)]);
    }

    /// The scrollers move as little as possible if it has another size.
    pub fn set(view: *View, r: Rect, image: ?*Image) void {
        for (&view.offset, &view.scrollers, 0..) |*offset, *scroller, i| {
            const direction: Direction = @fromBackingInt(@as(u1, @intCast(i)));
            const old = view.range(r, direction);
            const new = rangeOf(image, r, direction, 0);
            if (old.total == new.total) continue;
            scroller.position = null;
            const last = old.last();
            if (last == 0) {
                offset.* = 0;
                continue;
            }
            const part = @as(f32, @floatFromInt(offset.*)) / @as(f32, @floatFromInt(last)) * @as(f32, @floatFromInt(old.total)) / @as(f32, @floatFromInt(new.total));
            offset.* = @intFromFloat(@min(1, part) * @as(f32, @floatFromInt(new.last())));
        }
        if (view.image) |old| old.release();
        view.image = image;
    }

    fn directionAt(r: Rect, x: i32, y: i32) ?Direction {
        // This one is above the other
        if (bar(r, .down).contains(x, y)) return .down;
        return if (bar(r, .across).contains(x, y)) .across else null;
    }

    pub fn press(view: *View, r: Rect, x: i32, y: i32, other_button: bool) void {
        const direction = directionAt(r, x, y) orelse return;
        view.held = direction;
        const scroller = &view.scrollers[@backingInt(direction)];
        if (scroller.press(bar(r, direction), view.range(r, direction), x, y, other_button)) |step| view.take(r, direction, step);
    }

    pub fn drag(view: *View, r: Rect, x: i32, y: i32) void {
        const direction = view.held orelse return;
        const i = @backingInt(direction);
        view.offset[i] = view.scrollers[i].drag(bar(r, direction), view.range(r, direction), x, y) orelse return;
    }

    pub fn release(view: *View) void {
        for (&view.scrollers) |*scroller| scroller.release();
        view.held = null;
    }

    pub fn delay(view: View) ?c_int {
        return view.scrollers[@backingInt(view.held orelse return null)].delay();
    }

    pub fn tick(view: *View, r: Rect) void {
        const direction = view.held orelse return;
        if (view.scrollers[@backingInt(direction)].tick()) |step| view.take(r, direction, step);
    }

    const line = 4;

    /// Only above a scroller. It moves the lower one to the right when it turns up.
    pub fn wheel(view: *View, r: Rect, x: i32, y: i32, up: bool, step: Step) void {
        const direction = directionAt(r, x, y) orelse return;
        const page = view.range(r, direction).shown;
        const amount = switch (step) {
            .some => @divTrunc(page, 3),
            .line => line,
            .page => page,
        };
        view.move(r, direction, if (up == (direction == .down)) -amount else amount);
    }

    fn take(view: *View, r: Rect, direction: Direction, step: scroller_zig.Step) void {
        const page = view.range(r, direction).shown;
        view.move(r, direction, switch (step) {
            .back => -line,
            .forward => line,
            .page_back => -page,
            .page_forward => page,
        });
    }

    fn move(view: *View, r: Rect, direction: Direction, distance: i32) void {
        const i = @backingInt(direction);
        view.scrollers[i].position = null;
        view.offset[i] = @max(0, @min(view.offset[i] + distance, view.range(r, direction).last()));
    }

    pub fn paint(view: View, canvas: Canvas, r: Rect) void {
        draw.drawRelief(canvas, r, .sunken);
        for ([_]Direction{ .across, .down }) |direction| {
            view.scrollers[@backingInt(direction)].paint(canvas, bar(r, direction), view.range(r, direction));
        }
        const visible = viewport(r);
        if (view.image) |image| canvas.clipped(visible).draw(image, visible.x - view.offset[0], visible.y - view.offset[1]);
    }
};

const testing = @import("std").testing;

test View {
    // Space for 142 x 92 pixels
    const r: Rect = .{ .x = 15, .y = 20, .w = 165, .h = 115 };
    try testing.expectEqual(Rect{ .x = 37, .y = 22, .w = 142, .h = 92 }, View.viewport(r));
    var view: View = .{};
    view.press(r, 60, 125, false);
    try testing.expectEqual(null, view.delay());
    view.release();
    view.set(r, try Image.create(342, 192, .rgb));
    defer view.set(r, null);

    // The arrows of the lower one are at the left
    view.press(r, 60, 125, false);
    try testing.expectEqual([2]i32{ 4, 0 }, view.offset);
    try testing.expectEqual(200, view.delay());
    view.tick(r);
    try testing.expectEqual([2]i32{ 8, 0 }, view.offset);
    view.release();
    view.press(r, 40, 125, false);
    view.release();
    try testing.expectEqual([2]i32{ 4, 0 }, view.offset);
    view.press(r, 170, 125, false);
    view.release();
    try testing.expectEqual([2]i32{ 146, 0 }, view.offset);
    view.press(r, 170, 125, true);
    view.release();
    view.press(r, 170, 125, true);
    view.drag(r, 1000, 125);
    view.release();
    try testing.expectEqual([2]i32{ 200, 0 }, view.offset);

    // The wheel
    view.wheel(r, 100, 60, false, .some);
    try testing.expectEqual([2]i32{ 200, 0 }, view.offset);
    view.wheel(r, 100, 125, false, .some);
    try testing.expectEqual([2]i32{ 153, 0 }, view.offset);
    view.wheel(r, 100, 125, true, .page);
    view.wheel(r, 20, 60, false, .line);
    try testing.expectEqual([2]i32{ 200, 4 }, view.offset);
    view.wheel(r, 20, 60, false, .page);
    try testing.expectEqual([2]i32{ 200, 96 }, view.offset);

    // The end stays at the end, and what fits does not scroll
    view.set(r, try Image.create(242, 50, .rgb));
    try testing.expectEqual([2]i32{ 100, 0 }, view.offset);
    view.set(r, try Image.create(342, 192, .rgb));
    try testing.expectEqual([2]i32{ 141, 0 }, view.offset);
}
