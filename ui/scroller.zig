//! What moves contents that are higher than the space for them: a knob in a slot, and two arrows below.

const render = @import("render");
const draw = @import("draw.zig");
const pictures = @import("pictures.zig");
const Canvas = render.Canvas;
const Rect = render.Rect;
const colors = draw.colors;

pub const width = 20;
const button_size = width - 4;
/// The space for the two arrows below the knob.
const buttons_h = 2 * (button_size + 1);

/// Which part of the contents is visible. The unit is the business of the caller.
pub const Range = struct {
    first: i32,
    shown: i32,
    total: i32,

    /// What is the first visible one at the end.
    pub fn last(range: Range) i32 {
        return @max(0, range.total - range.shown);
    }
};

pub const Step = enum { back, forward, page_back, page_forward };

pub const Scroller = struct {
    held: Held = .nothing,
    /// Whether it has been held for so long that something was repeated.
    repeating: bool = false,
    /// Where the mouse has left the knob. It stays there until the contents move in another way.
    position: ?i32 = null,

    /// What the mouse has. Of the knob, it is where.
    const Held = union(enum) { nothing, back, forward, knob: i32 };

    const Knob = struct { y: i32, h: i32, slot: i32 };

    /// Relative to the start of the slot. None if there is nothing to scroll.
    pub fn knob(scroller: Scroller, r: Rect, range: Range) ?Knob {
        const last = range.last();
        if (last == 0) return null;
        const slot = r.h - 4 - buttons_h;
        const total: i64 = range.total;
        const h: i32 = @max(button_size, @as(i32, @intCast(@divTrunc(2 * @as(i64, slot) * range.shown + total, 2 * total))));
        const y = scroller.position orelse @as(i32, @intCast(@divTrunc(@as(i64, range.first) * (slot - h), last)));
        return .{ .y = y, .h = h, .slot = slot };
    }

    /// What to do now. The arrows go page by page with the other button of the mouse.
    pub fn press(scroller: *Scroller, r: Rect, range: Range, y: i32, other_button: bool) ?Step {
        scroller.repeating = false;
        const now = scroller.knob(r, range) orelse return null;
        const place = y - r.y - 2;
        if (place < now.y) return .page_back;
        if (place < now.y + now.h) {
            scroller.held = .{ .knob = place - now.y };
            scroller.position = now.y;
            return null;
        }
        if (place < now.slot) return .page_forward;
        const back = place < now.slot + button_size + 1;
        if (other_button) return if (back) .page_back else .page_forward;
        scroller.held = if (back) .back else .forward;
        return scroller.repeated();
    }

    /// Returns what is the first visible one now, if the mouse moves the knob.
    pub fn drag(scroller: *Scroller, r: Rect, range: Range, x: i32, y: i32) ?i32 {
        const now = scroller.knob(r, range) orelse return null;
        const place = y - r.y - 2;
        switch (scroller.held) {
            .nothing => return null,
            .knob => |offset| {
                const space = now.slot - now.h;
                const position = @max(0, @min(space, place - offset));
                scroller.position = position;
                if (space <= 0) return null;
                return @intCast(@divTrunc(@as(i64, position) * range.last(), space));
            },
            .back, .forward => {
                scroller.held = if (!r.contains(x, y) or place < now.slot) .nothing else if (place < now.slot + button_size + 1) .back else .forward;
                return null;
            },
        }
    }

    pub fn release(scroller: *Scroller) void {
        scroller.held = .nothing;
    }

    /// After how much time `tick` has to be called, in ms.
    pub fn delay(scroller: Scroller) ?c_int {
        return switch (scroller.held) {
            .nothing, .knob => null,
            .back, .forward => if (scroller.repeating) 40 else 200,
        };
    }

    pub fn tick(scroller: *Scroller) ?Step {
        scroller.repeating = true;
        return scroller.repeated();
    }

    fn repeated(scroller: Scroller) ?Step {
        return switch (scroller.held) {
            .nothing, .knob => null,
            .back => .back,
            .forward => .forward,
        };
    }

    pub fn paint(scroller: Scroller, canvas: Canvas, r: Rect, range: Range) void {
        canvas.fill(r, colors.gray);
        draw.drawRelief(canvas, r, .simple);
        const slot: Rect = .{ .x = r.x + 2, .y = r.y + 2, .w = r.w - 4, .h = r.h - 4 };
        const now = scroller.knob(r, range) orelse return paintSlot(canvas, r, slot);
        paintSlot(canvas, r, .{ .x = slot.x, .y = slot.y, .w = slot.w, .h = now.slot });
        const place: Rect = .{ .x = slot.x, .y = slot.y + now.y, .w = slot.w, .h = now.h };
        canvas.fill(place, colors.gray);
        const dimple = &pictures.dimple;
        dimple.draw(canvas, r.x + @divTrunc(r.w - dimple.width() - 1, 2), place.y + @divTrunc(now.h - dimple.height() - 1, 2));
        draw.drawRelief(canvas, place, .raised);
        const y = slot.y + now.slot + 1;
        paintButton(canvas, slot.x, y, if (scroller.held == .back) &pictures.pushed_up else &pictures.up, scroller.held == .back);
        paintButton(canvas, slot.x, y + button_size + 1, if (scroller.held == .forward) &pictures.pushed_down else &pictures.down, scroller.held == .forward);
    }

    fn paintButton(canvas: Canvas, x: i32, y: i32, picture: *const pictures.Picture, pushed: bool) void {
        const r: Rect = .{ .x = x, .y = y, .w = button_size, .h = button_size };
        if (pushed) canvas.fill(r, colors.white);
        draw.drawRelief(canvas, r, .raised);
        picture.draw(canvas, x + @divTrunc(button_size - picture.width(), 2), y + @divTrunc(button_size - picture.height(), 2));
    }

    /// Every other pixel is dark.
    fn paintSlot(canvas: Canvas, origin: Rect, r: Rect) void {
        var y = r.y;
        while (y < r.y + r.h) : (y += 1) {
            var x = r.x + (r.x - origin.x + y - origin.y + 1 & 1);
            while (x < r.x + r.w) : (x += 2) canvas.fill(.{ .x = x, .y = y, .w = 1, .h = 1 }, colors.dark_gray);
        }
    }
};
