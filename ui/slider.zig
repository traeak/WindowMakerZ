//! A line with a knob on it, which the mouse moves to choose a number. It goes from the left to the
//! right, or from the top to the bottom if it is not wider than high.

const std = @import("std");
const render = @import("render");
const draw = @import("draw.zig");
const Canvas = render.Canvas;
const Rect = render.Rect;
const colors = draw.colors;

pub const Slider = struct {
    /// It has to be less than `max`.
    min: i32,
    max: i32,
    value: i32,
    /// Whether everything that the knob passes is chosen, or only where it is released.
    continuous: bool = true,
    /// The knob follows the mouse.
    dragging: bool = false,

    /// How long it is in the direction in which it moves. It has a notch, unless it is shorter than 10.
    knob: i32 = 20,
    /// Behind the knob, for sliders that go to the right. The slider keeps it.
    image: ?*render.Image = null,

    pub fn set(slider: *Slider, value: i32) void {
        slider.value = @max(slider.min, @min(value, slider.max));
    }

    fn isVertical(r: Rect) bool {
        return r.w <= r.h;
    }

    /// How far the knob can move.
    fn space(slider: Slider, r: Rect) i32 {
        return (if (isVertical(r)) r.h else r.w) - 2 - slider.knob;
    }

    /// How far a point is from where the slider begins.
    fn distance(r: Rect, x: i32, y: i32) i32 {
        return if (isVertical(r)) y - r.y else x - r.x;
    }

    /// How far the knob is from there, without the edge.
    fn knobPlace(slider: Slider, r: Rect) i32 {
        return @divTrunc(slider.space(r) * (slider.value - slider.min), slider.max - slider.min);
    }

    fn valueAt(slider: Slider, r: Rect, place: i32) i32 {
        return slider.min + @divTrunc((place - @divTrunc(slider.knob, 2)) * (slider.max - slider.min), slider.space(r));
    }

    /// Beside the knob, the value changes by one, or the knob jumps there and
    /// follows the mouse. Returns whether something has been chosen.
    pub fn press(slider: *Slider, r: Rect, x: i32, y: i32, jump: bool) bool {
        const place = distance(r, x, y);
        const knob = slider.knobPlace(r);
        const on_knob = place >= knob and place <= knob + slider.knob;
        slider.dragging = on_knob or jump;
        if (on_knob) return false;
        const wanted = slider.valueAt(r, place);
        slider.set(if (jump) wanted else if (wanted < slider.value) slider.value - 1 else slider.value + 1);
        return true;
    }

    pub fn drag(slider: *Slider, r: Rect, x: i32, y: i32) bool {
        if (slider.dragging) slider.set(slider.valueAt(r, distance(r, x, y)));
        return slider.dragging;
    }

    pub fn wheel(slider: *Slider, up: bool) bool {
        const old = slider.value;
        slider.set(if (up) old - 1 else old + 1);
        return slider.value != old;
    }

    pub fn paint(slider: Slider, canvas: Canvas, r: Rect) void {
        const right = r.x + r.w - 1;
        const bottom = r.y + r.h - 1;
        var y = r.y;
        while (y <= bottom) : (y += 1) {
            var x = r.x + 1 - @mod(y - r.y, 2);
            while (x <= right) : (x += 2) canvas.fill(.{ .x = x, .y = y, .w = 1, .h = 1 }, colors.dark_gray);
        }
        const place = slider.knobPlace(r) + 1;
        if (slider.image) |image| canvas.draw(image, r.x + 1, r.y + 1);
        const knob: Rect = if (isVertical(r))
            .{ .x = r.x + 1, .y = r.y + place, .w = r.w - 2, .h = slider.knob }
        else
            .{ .x = r.x + place, .y = r.y + 1, .w = slider.knob, .h = r.h - 2 };
        if (slider.knob < 10) {
            canvas.fill(knob, colors.gray);
            draw.drawRelief(canvas, knob, .raised);
        } else if (isVertical(r)) paintVerticalKnob(canvas, knob) else paintKnob(canvas, knob);
        canvas.line(r.x, r.y, r.x, bottom, colors.black);
        canvas.line(r.x, r.y, right, r.y, colors.black);
        canvas.line(right, r.y, right, bottom, colors.white);
        canvas.line(r.x, bottom, right, bottom, colors.white);
    }

    /// It has a notch in the middle.
    fn paintKnob(canvas: Canvas, r: Rect) void {
        const right = r.x + r.w - 1;
        const bottom = r.y + r.h - 1;
        const middle = r.x + @divTrunc(r.w, 2);
        canvas.fill(r, colors.gray);
        canvas.line(r.x, r.y, right - 2, r.y, colors.white);
        canvas.line(r.x, r.y, r.x, bottom - 1, colors.white);
        canvas.line(r.x + 1, r.y, r.x + 1, bottom - 2, colors.white);
        canvas.line(middle - 2, r.y + 1, middle - 2, bottom - 2, colors.dark_gray);
        canvas.line(middle - 1, r.y, middle - 1, bottom - 2, colors.white);
        canvas.line(right - 2, r.y, right - 2, bottom - 1, colors.dark_gray);
        canvas.line(right - 1, r.y, right - 1, bottom - 1, colors.black);
        canvas.line(right, r.y, right, bottom, colors.dark_gray);
        canvas.line(r.x + 1, bottom - 1, middle - 2, bottom - 1, colors.dark_gray);
        canvas.line(middle, bottom - 1, right - 2, bottom - 1, colors.dark_gray);
        canvas.line(r.x, bottom, right - 1, bottom, colors.black);
    }

    fn paintVerticalKnob(canvas: Canvas, r: Rect) void {
        const right = r.x + r.w - 1;
        const bottom = r.y + r.h - 1;
        const middle = r.y + @divTrunc(r.h, 2);
        canvas.fill(r, colors.gray);
        canvas.line(r.x, r.y, r.x, bottom - 2, colors.white);
        canvas.line(r.x + 1, r.y, r.x + 1, bottom - 2, colors.white);
        canvas.line(right - 1, r.y + 1, right - 1, middle - 2, colors.dark_gray);
        canvas.line(right - 1, middle, right - 1, bottom - 1, colors.dark_gray);
        canvas.line(r.x, r.y, right - 1, r.y, colors.white);
        canvas.line(r.x + 1, middle - 2, right - 2, middle - 2, colors.dark_gray);
        canvas.line(r.x, middle - 1, right - 2, middle - 1, colors.white);
        canvas.line(right, r.y, right, bottom - 1, colors.black);
        canvas.line(r.x, bottom - 2, right - 1, bottom - 2, colors.dark_gray);
        canvas.line(r.x, bottom - 1, right, bottom - 1, colors.black);
        canvas.line(r.x, bottom, right, bottom, colors.dark_gray);
    }
};

const testing = std.testing;

test "where the knob is and what the mouse chooses" {
    const r: Rect = .{ .x = 100, .y = 0, .w = 122, .h = 15 };
    var slider: Slider = .{ .min = 10, .max = 60, .value = 10 };
    // Beside the knob it goes one step, also when there is none left
    try testing.expect(slider.press(r, 180, 5, false));
    try testing.expectEqual(11, slider.value);
    try testing.expect(!slider.drag(r, 200, 5));
    try testing.expectEqual(11, slider.value);

    // The middle of the knob is where the mouse is
    try testing.expect(!slider.press(r, 110, 5, false));
    try testing.expect(slider.drag(r, 160, 5));
    try testing.expectEqual(35, slider.value);
    try testing.expect(slider.drag(r, 1000, 5));
    try testing.expectEqual(60, slider.value);
    try testing.expectEqual(100, slider.knobPlace(r));
    try testing.expect(slider.drag(r, -1000, 5));
    try testing.expectEqual(10, slider.value);

    slider.dragging = false;
    try testing.expect(slider.press(r, 160, 5, true));
    try testing.expectEqual(35, slider.value);
    try testing.expect(slider.dragging);

    slider.set(59);
    try testing.expect(slider.wheel(false));
    try testing.expect(!slider.wheel(false));
    try testing.expectEqual(60, slider.value);
}

test "a short knob" {
    const r: Rect = .{ .x = 0, .y = 0, .w = 130, .h = 16 };
    var slider: Slider = .{ .min = 0, .max = 240, .value = 0, .knob = 8 };
    try testing.expect(slider.press(r, 9, 5, false));
    try testing.expect(!slider.press(r, 8, 5, false));
    try testing.expect(slider.drag(r, 64, 5));
    try testing.expectEqual(120, slider.value);
    try testing.expectEqual(60, slider.knobPlace(r));
}

test "one that goes down" {
    const r: Rect = .{ .x = 100, .y = 50, .w = 12, .h = 122 };
    var slider: Slider = .{ .min = 0, .max = 100, .value = 0 };
    try testing.expect(slider.press(r, 105, 170, false));
    try testing.expectEqual(1, slider.value);
    try testing.expect(!slider.press(r, 105, 60, false));
    try testing.expect(slider.drag(r, 900, 110));
    try testing.expectEqual(50, slider.value);
    try testing.expectEqual(50, slider.knobPlace(r));
    slider.dragging = false;
    try testing.expect(slider.press(r, 105, 60, false));
    try testing.expectEqual(49, slider.value);
}
