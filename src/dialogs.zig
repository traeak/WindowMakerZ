//! The dialogs of the window manager.

const common = @import("common.zig");
const commandline = @import("commandline.zig");
const c = common.c;
const tr = common.tr;
const dialogwindow = @import("dialogwindow.zig");
const DialogWindow = dialogwindow.DialogWindow;
const Scale = dialogwindow.Scale;
const fonts = @import("fonts.zig");
const paint = @import("paint.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const xinerama = @import("xinerama.zig");
const render = @import("render");
const ui = @import("ui");

/// What the dialogs with buttons return.
pub const Answer = struct {
    pub const default = 0;
    pub const alternate = 1;
    pub const other = -1;
};

/// A question with up to three buttons.
const Alert = struct {
    dialog: DialogWindow,
    buttons: [3]?*ui.Widget = @splat(null),
    result: c_int = Answer.default,
    done: bool = false,

    fn init(alert: *Alert, screen: *screens.Screen, title: ?[*:0]const u8, message: ?[*:0]const u8, names: [3]?[*:0]const u8) error{OutOfMemory}!void {
        const scale: Scale = .current();
        const font = fonts.system(.normal, 0);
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
        const logo: ?*render.Image = if (screen.logo) |image| @ptrCast(c.RCloneImage(image)) else null;
        if (logo) |image| _ = try panel.addLabel(.{ .x = edge, .y = edge, .w = 64, .h = inner_h }, .{ .font = font, .image = image });
        const title_x = edge + 64 + 10;
        if (title != null) _ = try panel.addLabel(
            .{ .x = title_x, .y = edge, .w = w - edge - title_x, .h = inner_h },
            .{ .text = paint.textOf(title), .font = fonts.system(.bold, 24) },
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
        const results = [3]c_int{ Answer.default, Answer.alternate, Answer.other };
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

pub fn wMessageDialog(screen: *screens.Screen, title: ?[*:0]const u8, message: ?[*:0]const u8, default: ?[*:0]const u8, alternate: ?[*:0]const u8, other: ?[*:0]const u8) c_int {
    var alert: Alert = undefined;
    alert.init(screen, title, message, .{ default, alternate, other }) catch common.oom();
    return alert.run();
}

/// Comes when the user is doing something else. So it does no harm to press Return or Escape.
pub fn wWarningDialog(screen: *screens.Screen, title: ?[*:0]const u8, message: ?[*:0]const u8, harmless: ?[*:0]const u8, alternate: ?[*:0]const u8) c_int {
    var alert: Alert = undefined;
    alert.init(screen, title, message, .{ harmless, alternate, null }) catch common.oom();
    alert.dialog.panel.on_escape = alert.buttons[0];
    return alert.run();
}

pub fn wExitDialog(screen: *screens.Screen, title: ?[*:0]const u8, message: ?[*:0]const u8, default: ?[*:0]const u8, alternate: ?[*:0]const u8, other: ?[*:0]const u8) c_int {
    var alert: Alert = undefined;
    alert.init(screen, title, message, .{ default, alternate, other }) catch common.oom();
    const scale: Scale = .current();
    const panel = &alert.dialog.panel;
    const space = scale.x(10);
    const h = scale.y(44);
    _ = panel.addButton(
        .{ .x = space, .y = panel.image.height - h + space, .w = @divTrunc(panel.image.width, 2), .h = h - 2 * space },
        .{
            .kind = .@"switch",
            .text = paint.textOf(tr("Save workspace state")),
            .font = fonts.system(.normal, 0),
            .selected = preferences.save_session_on_exit,
        },
        .init(&alert, toggleSaveSession),
    ) catch common.oom();
    return alert.run();
}

fn toggleSaveSession(_: *Alert, widget: *ui.Widget) void {
    preferences.save_session_on_exit = widget.isSelected();
}

/// A question with a line of text for the answer.
const Input = struct {
    dialog: DialogWindow,
    field: *ui.Widget,
    ok: *ui.Widget,
    accepted: bool = false,
    done: bool = false,
    /// For commands.
    history: ?commandline.History = null,
    completion: ?commandline.Completion = null,

    fn init(input: *Input, screen: *screens.Screen, title: ?[*:0]const u8, message: ?[*:0]const u8, text: ?[*:0]const u8) error{OutOfMemory}!void {
        const scale: Scale = .current();
        const font = fonts.system(.normal, 0);
        input.* = .{ .dialog = undefined, .field = undefined, .ok = undefined };
        const large = fonts.system(.bold, scale.y(24));
        const x = scale.x(20);
        // Wide enough for the texts, if the monitor is
        const text_w = @max(large.width(paint.textOf(title)), font.width(paint.textOf(message))) + scale.x(4);
        const head = xinerama.wGetRectForHead(screen, xinerama.wGetHeadForPointerLocation(screen));
        const widest = common.cast(i32, head.size.width) - 2 * x;
        const w = @max(scale.x(320) - 2 * x, @min(text_w, widest - 2 * x));
        const whole_w = w + 2 * x;
        input.dialog.init(screen, whole_w, scale.y(160));
        const panel = &input.dialog.panel;
        if (title != null) {
            _ = try panel.addLabel(.{ .x = x, .y = scale.y(16), .w = w, .h = large.height + scale.y(4) }, .{ .text = paint.textOf(title), .font = large });
        }
        if (message != null) _ = try panel.addLabel(
            .{ .x = x, .y = scale.y(50), .w = w, .h = 2 * font.height },
            .{ .text = paint.textOf(message), .font = font, .wrap = text_w > w },
        );
        input.field = try panel.addField(.{ .x = x, .y = scale.y(85), .w = w, .h = scale.y(20) }, font, paint.textOf(text), true);

        const ok = paint.textOf(tr("OK"));
        const cancel = paint.textOf(tr("Cancel"));
        const button_w = @max(font.width(ok) + ui.arrow.width(), font.width(cancel)) + scale.x(30);
        const step = button_w + scale.x(10);
        const place: render.Rect = .{ .x = whole_w - scale.x(10) - step, .y = scale.y(124), .w = button_w, .h = scale.y(24) };
        input.ok = try panel.addButton(place, .{ .text = ok, .font = font, .picture = .{ ui.arrow, ui.pushed_arrow } }, .init(input, choose));
        var left = place;
        left.x -= step;
        panel.on_enter = input.ok;
        panel.on_escape = try panel.addButton(left, .{ .text = cancel, .font = font }, .init(input, choose));
    }

    fn choose(input: *Input, widget: *ui.Widget) void {
        input.accepted = widget == input.ok;
        input.done = true;
    }

    /// The answer is for free(). Null if the user cancels it.
    fn run(input: *Input) error{OutOfMemory}!?[*:0]u8 {
        input.dialog.show(null);
        input.dialog.runUntil(&input.done);
        input.dialog.hide();
        defer input.dialog.deinit();
        if (input.completion) |*completion| completion.deinit();
        defer if (input.history) |*history| history.deinit();
        if (!input.accepted) return null;
        const line = input.field.text();
        if (input.history) |*history| try history.save(line);
        return (try common.gpa.dupeSentinel(u8, line, 0)).ptr;
    }

    fn help(context: *anyopaque, widget: *ui.Widget, key: ui.Key) bool {
        const input: *Input = @ptrCast(@alignCast(context));
        return input.helpWith(widget, key) catch common.oom();
    }

    fn helpWith(input: *Input, widget: *ui.Widget, key: ui.Key) error{OutOfMemory}!bool {
        if (key.symbol == .tab) {
            if (input.completion == null) input.completion = try .init(widget.text(), widget.kind.field.cursor);
            const result = try input.completion.?.next();
            try widget.setText(result.text);
            widget.setCursor(result.cursor);
            return true;
        }
        if (input.completion) |*completion| completion.deinit();
        input.completion = null;
        const history = &input.history.?;
        const line = switch (key.symbol) {
            .up => try history.older(widget.text()),
            .down => history.newer(),
            else => return false,
        };
        if (line) |new| try widget.setText(new);
        return true;
    }
};

/// Begins with this text. The answer is for free(), and null if the user cancels it.
pub fn wInputDialog(screen: *screens.Screen, title: ?[*:0]const u8, message: ?[*:0]const u8, text: ?[*:0]const u8) ?[*:0]u8 {
    var input: Input = undefined;
    input.init(screen, title, message, text) catch common.oom();
    return input.run() catch common.oom();
}

/// Like the other one, but for commands. Each name has a history of its own.
pub fn wAdvancedInputDialog(screen: *screens.Screen, title: ?[*:0]const u8, message: ?[*:0]const u8, name: []const u8, text: ?[*:0]const u8) ?[*:0]u8 {
    var input: Input = undefined;
    input.init(screen, title, message, text) catch common.oom();
    input.history = commandline.History.load(name) catch common.oom();
    input.field.key_filter = .{ .context = &input, .call = Input.help };
    return input.run() catch common.oom();
}
