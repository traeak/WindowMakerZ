//! A button that reacts only to double clicks, to try how fast they have to be.

const std = @import("std");
const base = @import("base");
const common = @import("common.zig");
const defaults = @import("defaults.zig");
const host_zig = @import("host.zig");
const render = @import("render");
const ui = @import("ui");
const c = common.c;
const Rect = render.Rect;
const Widget = ui.Widget;

pub const DoubleClickTest = struct {
    host: *host_zig.Host,
    widget: *Widget,
    text: [:0]const u8,
    /// Changes with every double click.
    is_down: bool,
    /// While it waits for the second click.
    timer: ?base.handlers.Id,

    pub fn create(tester: *DoubleClickTest, host: *host_zig.Host, place: Rect, text: [:0]const u8) error{OutOfMemory}!void {
        tester.* = .{ .host = host, .widget = undefined, .text = text, .is_down = false, .timer = null };
        tester.widget = try host.panel.addDrawing(place, .{ .context = tester, .paint = paint, .press = onPress });
    }

    fn paint(context: *anyopaque, canvas: render.Canvas, r: Rect) void {
        const tester: *const DoubleClickTest = @ptrCast(@alignCast(context));
        if (tester.timer != null) canvas.fill(r, ui.colors.white);
        ui.drawRelief(canvas, r, if (tester.is_down) .sunken else .raised);
        const font = tester.host.font;
        const offset: i32 = @intFromBool(tester.is_down);
        const x = r.x + @divTrunc(r.w - font.width(tester.text), 2);
        const y = r.y + @divTrunc(r.h - font.height, 2);
        canvas.text(font, x + offset, y + offset, tester.text, ui.colors.black);
    }

    fn onPress(context: *anyopaque, widget: *Widget, point: ui.Event.Point) void {
        const tester: *DoubleClickTest = @ptrCast(@alignCast(context));
        if (tester.timer) |id| base.handlers.deleteTimer(id);
        tester.timer = null;
        if (point.clicks % 2 == 0) {
            tester.is_down = !tester.is_down;
        } else {
            tester.timer = base.handlers.addTimer(@intCast(defaults.double_click_delay), onTimeout, tester);
        }
        widget.paint();
    }

    fn onTimeout(data: ?*anyopaque) callconv(.c) void {
        const tester: *DoubleClickTest = @ptrCast(@alignCast(data));
        tester.timer = null;
        tester.widget.paint();
        tester.host.update();
    }
};
