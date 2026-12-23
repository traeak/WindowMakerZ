//! The dialogs of the window manager.

const common = @import("common.zig");
const c = common.c;
const tr = common.tr;
const DialogWindow = @import("dialogwindow.zig").DialogWindow;
const fonts = @import("fonts.zig");
const paint = @import("paint.zig");
const render = @import("render");
const ui = @import("ui");

/// Sizes grow with the font of the system.
const Scale = struct {
    width: c_int,
    height: c_int,

    fn of(screen: *c.WScreen) Scale {
        var scale: Scale = undefined;
        c.WMGetScaleBaseFromSystemFont(screen.wmscreen, &scale.width, &scale.height);
        return scale;
    }

    fn x(scale: Scale, value: i32) i32 {
        return scaled(value, 177, scale.width);
    }

    fn y(scale: Scale, value: i32) i32 {
        return scaled(value, 15, scale.height);
    }

    fn scaled(value: i32, base: f64, now: c_int) i32 {
        return @trunc(@as(f64, @floatFromInt(value)) / base * @as(f64, @floatFromInt(now)) + 0.5);
    }
};

const Weight = enum { normal, bold };

/// Size 0 is the usual one.
fn systemFont(screen: *c.WScreen, weight: Weight, size: c_int) *render.Font {
    const font = switch (weight) {
        .normal => c.WMSystemFontOfSize(screen.wmscreen, size),
        .bold => c.WMBoldSystemFontOfSize(screen.wmscreen, size),
    };
    defer c.WMReleaseFont(font);
    return fonts.get(font);
}

/// A question with up to three buttons.
const Alert = struct {
    dialog: DialogWindow,
    buttons: [3]?*ui.Widget = @splat(null),
    result: c_int = c.WAPRDefault,
    done: bool = false,

    fn init(alert: *Alert, screen: *c.WScreen, title: [*c]const u8, message: [*c]const u8, names: [3][*c]const u8) error{OutOfMemory}!void {
        const scale: Scale = .of(screen);
        const font = systemFont(screen, .normal, 0);
        const margin = scale.y(5);
        const top_h = 64 + 2 * margin;
        const bottom_h = scale.y(44);
        const w = scale.x(400);
        // As WINGs has it: the upper part is higher than there is space for
        const h = 64 + 3 * margin + 2 + (if (message != null) font.height * 4 + margin else 0) + bottom_h;
        alert.* = .{ .dialog = undefined };
        alert.dialog.init(screen, w, h);
        const panel = &alert.dialog.panel;

        const edge = scale.x(5);
        const inner_h = top_h - 2 * edge;
        const logo: ?*render.Image = if (c.WMGetApplicationIconImage(screen.wmscreen)) |image| @ptrCast(c.RCloneImage(image)) else null;
        if (logo) |image| _ = try panel.addLabel(.{ .x = edge, .y = edge, .w = 64, .h = inner_h }, .{ .font = font, .image = image });
        const title_x = edge + 64 + 10;
        if (title != null) _ = try panel.addLabel(
            .{ .x = title_x, .y = edge, .w = w - edge - title_x, .h = inner_h },
            .{ .text = paint.textOf(title), .font = systemFont(screen, .bold, 24) },
        );
        const line_y = top_h + margin;
        _ = try panel.addLine(.{ .x = 0, .y = line_y, .w = w, .h = 2 }, .groove);
        const message_y = line_y + 2 + margin;
        if (message != null) _ = try panel.addLabel(
            .{ .x = 0, .y = message_y, .w = w, .h = h - bottom_h - margin - message_y },
            .{ .text = paint.textOf(message), .font = font, .alignment = .center, .wrap = true },
        );

        // The first one is at the right
        const space = scale.x(10);
        var widths: [3]i32 = undefined;
        for (&widths, names, 0..) |*width, name, i| {
            width.* = font.width(paint.textOf(name)) + scale.x(30) + if (i == 0) ui.arrow.width() else 0;
        }
        const widest = @max(widths[0], widths[1], widths[2]);
        if ((widest + space) * 3 < w) {
            widths = @splat(widest);
        } else {
            const left = @divTrunc(w - 4 * space - widths[0] - widths[1] - widths[2], 3);
            for (&widths) |*width| width.* += left;
        }
        var x = w - space;
        for (&alert.buttons, names, widths, 0..) |*button, name, width, i| {
            if (name == null) continue;
            x -= width + if (i == 0) 0 else scale.x(5);
            button.* = try panel.addButton(
                .{ .x = x, .y = h - bottom_h + space, .w = width, .h = bottom_h - 2 * space },
                .{ .text = paint.textOf(name), .font = font, .picture = if (i == 0) .{ ui.arrow, ui.pushed_arrow } else null },
                .init(alert, choose),
            );
        }
        panel.on_enter = alert.buttons[0];
        panel.on_escape = alert.buttons[2] orelse alert.buttons[1] orelse alert.buttons[0];
    }

    fn choose(alert: *Alert, widget: *ui.Widget) void {
        const results = [3]c_int{ c.WAPRDefault, c.WAPRAlternate, c.WAPROther };
        for (alert.buttons, results) |button, result| if (button == widget) {
            alert.result = result;
        };
        alert.done = true;
    }

    fn run(alert: *Alert) c_int {
        alert.dialog.show(null);
        alert.dialog.runUntil(&alert.done);
        alert.dialog.hide();
        alert.dialog.deinit();
        return alert.result;
    }
};

export fn wMessageDialog(screen: *c.WScreen, title: [*c]const u8, message: [*c]const u8, default: [*c]const u8, alternate: [*c]const u8, other: [*c]const u8) c_int {
    var alert: Alert = undefined;
    alert.init(screen, title, message, .{ default, alternate, other }) catch common.oom();
    return alert.run();
}

export fn wExitDialog(screen: *c.WScreen, title: [*c]const u8, message: [*c]const u8, default: [*c]const u8, alternate: [*c]const u8, other: [*c]const u8) c_int {
    var alert: Alert = undefined;
    alert.init(screen, title, message, .{ default, alternate, other }) catch common.oom();
    const scale: Scale = .of(screen);
    const panel = &alert.dialog.panel;
    const space = scale.x(10);
    const h = scale.y(44);
    _ = panel.addButton(
        .{ .x = space, .y = panel.image.height - h + space, .w = @divTrunc(panel.image.width, 2), .h = h - 2 * space },
        .{
            .kind = .@"switch",
            .text = paint.textOf(tr("Save workspace state")),
            .font = systemFont(screen, .normal, 0),
            .selected = c.wPreferences.save_session_on_exit != 0,
        },
        .init(&alert, toggleSaveSession),
    ) catch common.oom();
    return alert.run();
}

fn toggleSaveSession(_: *Alert, widget: *ui.Widget) void {
    c.wPreferences.save_session_on_exit = @intFromBool(widget.isSelected());
}
