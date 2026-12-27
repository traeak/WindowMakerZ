//! What moves contents that are larger than the space for them: a knob in a slot, and two arrows. They
//! are below it, or at the left if it moves the contents sideways. There can be none.

const render = @import("render");
const draw = @import("draw.zig");
const pictures = @import("pictures.zig");
const Canvas = render.Canvas;
const Rect = render.Rect;
const colors = draw.colors;

pub const width = 20;
const button_size = width - 4;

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

/// In the functions, y goes along the slot, so everything is turned if that is horizontal.
pub const Scroller = struct {
    horizontal: bool = false,
    has_arrows: bool = true,
    held: Held = .nothing,
    /// Whether it has been held for so long that something was repeated.
    repeating: bool = false,
    /// Where the mouse has left the knob. It stays there until the contents move in another way.
    position: ?i32 = null,

    /// What the mouse has. Of the knob, it is where.
    const Held = union(enum) { nothing, back, forward, knob: i32 };

    const Knob = struct { y: i32, h: i32, slot: i32 };

    /// Turning it again gives the first one.
    fn turned(scroller: Scroller, r: Rect) Rect {
        return if (scroller.horizontal) .{ .x = r.y, .y = r.x, .w = r.h, .h = r.w } else r;
    }

    /// The space for the two arrows.
    fn buttonSpace(scroller: Scroller) i32 {
        return if (scroller.has_arrows) 2 * (button_size + 1) else 0;
    }

    /// Where the slot of the knob is.
    fn slotStart(scroller: Scroller) i32 {
        return if (scroller.horizontal) 2 + scroller.buttonSpace() else 2;
    }

    /// Relative to the start of the slot. None if there is nothing to scroll.
    pub fn knob(scroller: Scroller, place: Rect, range: Range) ?Knob {
        const r = scroller.turned(place);
        const last = range.last();
        if (last == 0) return null;
        const slot = r.h - 4 - scroller.buttonSpace();
        const total: i64 = range.total;
        const h: i32 = @max(button_size, @as(i32, @intCast(@divTrunc(2 * @as(i64, slot) * range.shown + total, 2 * total))));
        const y = scroller.position orelse @as(i32, @intCast(@divTrunc(@as(i64, range.first) * (slot - h), last)));
        return .{ .y = y, .h = h, .slot = slot };
    }

    /// What to do now. The arrows go page by page with the other button of the mouse.
    pub fn press(scroller: *Scroller, r: Rect, range: Range, x: i32, y: i32, other_button: bool) ?Step {
        scroller.repeating = false;
        const now = scroller.knob(r, range) orelse return null;
        const place = scroller.along(r, x, y);
        if (scroller.buttonAt(now, place)) |button| {
            const back = button == .back;
            if (other_button) return if (back) .page_back else .page_forward;
            scroller.held = if (back) .back else .forward;
            return scroller.repeated();
        }
        if (place < now.y) return .page_back;
        if (place < now.y + now.h) {
            scroller.held = .{ .knob = place - now.y };
            scroller.position = now.y;
            return null;
        }
        return .page_forward;
    }

    /// How far a point is from the start of the slot.
    fn along(scroller: Scroller, r: Rect, x: i32, y: i32) i32 {
        return (if (scroller.horizontal) x - r.x else y - r.y) - scroller.slotStart();
    }

    fn buttonAt(scroller: Scroller, now: Knob, place: i32) ?enum { back, forward } {
        if (!scroller.has_arrows or if (scroller.horizontal) place >= 0 else place < now.slot) return null;
        const first = if (scroller.horizontal) -scroller.buttonSpace() else now.slot;
        return if (place < first + button_size + 1) .back else .forward;
    }

    /// Returns what is the first visible one now, if the mouse moves the knob.
    pub fn drag(scroller: *Scroller, r: Rect, range: Range, x: i32, y: i32) ?i32 {
        const now = scroller.knob(r, range) orelse return null;
        const place = scroller.along(r, x, y);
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
                const button = if (r.contains(x, y)) scroller.buttonAt(now, place) else null;
                scroller.held = if (button) |which| if (which == .back) .back else .forward else .nothing;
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

    pub fn paint(scroller: Scroller, canvas: Canvas, whole: Rect, range: Range) void {
        canvas.fill(whole, colors.gray);
        draw.drawRelief(canvas, whole, .simple);
        const r = scroller.turned(whole);
        const across: Rect = .{ .x = r.x + 2, .y = r.y + 2, .w = r.w - 4, .h = r.h - 4 };
        const now = scroller.knob(whole, range) orelse return paintSlot(canvas, whole, scroller.turned(across));
        const slot: Rect = .{ .x = across.x, .y = r.y + scroller.slotStart(), .w = across.w, .h = now.slot };
        paintSlot(canvas, whole, scroller.turned(slot));
        const place = scroller.turned(.{ .x = slot.x, .y = slot.y + now.y, .w = slot.w, .h = now.h });
        canvas.fill(place, colors.gray);
        const dimple = &pictures.dimple;
        dimple.draw(canvas, place.x + @divTrunc(place.w - dimple.width() - 1, 2), place.y + @divTrunc(place.h - dimple.height() - 1, 2));
        draw.drawRelief(canvas, place, .raised);
        if (!scroller.has_arrows) return;
        const y = if (scroller.horizontal) across.y else slot.y + now.slot + 1;
        const normal, const pushed = if (scroller.horizontal)
            .{ [2]*const pictures.Picture{ &pictures.left, &pictures.right }, [2]*const pictures.Picture{ &pictures.pushed_left, &pictures.pushed_right } }
        else
            .{ [2]*const pictures.Picture{ &pictures.up, &pictures.down }, [2]*const pictures.Picture{ &pictures.pushed_up, &pictures.pushed_down } };
        for ([2]bool{ scroller.held == .back, scroller.held == .forward }, 0..) |is_held, i| {
            const button = scroller.turned(.{ .x = slot.x, .y = y + @as(i32, @intCast(i)) * (button_size + 1), .w = button_size, .h = button_size });
            paintButton(canvas, button.x, button.y, if (is_held) pushed[i] else normal[i], is_held);
        }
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
