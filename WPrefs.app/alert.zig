//! Messages and questions in a window of their own.

const std = @import("std");
const common = @import("common.zig");
const Dialog = @import("dialog.zig").Dialog;
const render = @import("render");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;

/// Which button the user has pressed, from the right to the left.
pub const Answer = enum { default, alternate, other };

/// Returns when the user has seen the message.
pub fn tell(screen: *c.WMScreen, owner: ?*c.WMWindow, title: []const u8, message: []const u8) void {
    _ = ask(screen, owner, title, message, .{ common.tr("OK"), null, null });
}

/// The buttons are in the order of the answers.
pub fn ask(screen: *c.WMScreen, owner: ?*c.WMWindow, title: []const u8, message: []const u8, texts: [3]?[]const u8) Answer {
    var alert: Alert = undefined;
    alert.create(screen, owner, title, message, texts) catch common.oom();
    alert.dialog.placeAbove(owner);
    alert.dialog.run();
    alert.dialog.destroy();
    return alert.answer;
}

const Alert = struct {
    dialog: Dialog,
    buttons: [3]?*ui.Widget = @splat(null),
    answer: Answer = .default,

    const w = 400;
    const h = 180;

    fn create(alert: *Alert, screen: *c.WMScreen, owner: ?*c.WMWindow, title: []const u8, message: []const u8, texts: [3]?[]const u8) error{OutOfMemory}!void {
        alert.* = .{ .dialog = undefined };
        try alert.dialog.create(screen, owner, "alertPanel", c.WMTitledWindowMask, w, h);
        const host = &alert.dialog.host;
        const panel = &host.panel;
        const font = host.fontOfSize(12);
        _ = try panel.addLabel(.{ .x = 5, .y = 5, .w = 64, .h = 64 }, .{ .font = font, .image = programIcon(screen) });
        _ = try panel.addLabel(.{ .x = 79, .y = 5, .w = w - 84, .h = 64 }, .{ .text = title, .font = host.boldFontOfSize(24) });
        _ = try panel.addLine(.{ .x = 0, .y = 79, .w = w, .h = 2 }, .groove);
        _ = try panel.addLabel(.{ .x = 0, .y = 86, .w = w, .h = 45 }, .{ .text = message, .font = font, .alignment = .center, .wrap = true });

        var x: i32 = w - 10;
        for (&alert.buttons, texts, widthsOf(font, texts), 0..) |*button, wanted, width, i| {
            const text = wanted orelse continue;
            x -= width + @as(i32, if (i == 0) 0 else 5);
            button.* = try panel.addButton(
                .{ .x = x, .y = 146, .w = width, .h = 24 },
                .{ .text = text, .font = font, .picture = if (i == 0) .{ ui.arrow, ui.pushed_arrow } else null },
                .init(alert, choose),
            );
        }
        panel.on_enter = alert.buttons[0];
        // Never the one that says yes to more than the question
        panel.on_escape = alert.buttons[1] orelse alert.buttons[0];
        alert.dialog.finish();
    }

    /// All the same if there is enough space. Those that are missing count as well.
    fn widthsOf(font: *render.Font, texts: [3]?[]const u8) [3]i32 {
        var widths: [3]i32 = undefined;
        for (&widths, texts, 0..) |*width, text, i| width.* = font.width(text orelse "") + 30 + if (i == 0) ui.arrow.width() else 0;
        const widest = @max(widths[0], widths[1], widths[2]);
        if ((widest + 10) * 3 < w) return @splat(widest);
        const left = @divTrunc(w - 40 - widths[0] - widths[1] - widths[2], 3);
        for (&widths) |*width| width.* += left;
        return widths;
    }

    fn choose(alert: *Alert, widget: *ui.Widget) void {
        for (alert.buttons, std.enums.values(Answer)) |button, answer| if (button == widget) {
            alert.answer = answer;
        };
        alert.dialog.done = true;
    }
};

/// Null if there is none. The caller has to release it.
pub fn programIcon(screen: *c.WMScreen) ?*render.Image {
    return @ptrCast(c.RCloneImage(c.WMGetApplicationIconImage(screen) orelse return null));
}

/// A question with a line of text for the answer, which has this one at first. The caller has to free the
/// result. Null if the user cancels.
pub fn askText(screen: *c.WMScreen, owner: ?*c.WMWindow, title: []const u8, message: []const u8, text: []const u8) error{OutOfMemory}!?[:0]u8 {
    var question: Question = undefined;
    try question.create(screen, owner, title, message);
    defer question.dialog.destroy();
    try question.field.setText(text);
    question.dialog.placeAbove(owner);
    question.dialog.run();
    return if (question.accepted) try gpa.dupeSentinel(u8, question.field.text(), 0) else null;
}

const Question = struct {
    dialog: Dialog,
    field: *ui.Widget,
    ok: *ui.Widget,
    accepted: bool = false,

    fn create(question: *Question, screen: *c.WMScreen, owner: ?*c.WMWindow, title: []const u8, message: []const u8) error{OutOfMemory}!void {
        question.* = .{ .dialog = undefined, .field = undefined, .ok = undefined };
        try question.dialog.create(screen, owner, "inputPanel", c.WMTitledWindowMask, 320, 160);
        const host = &question.dialog.host;
        const panel = &host.panel;
        const font = host.fontOfSize(12);
        const large = host.boldFontOfSize(24);
        _ = try panel.addLabel(.{ .x = 20, .y = 16, .w = 280, .h = large.height + 4 }, .{ .text = title, .font = large });
        _ = try panel.addLabel(.{ .x = 20, .y = 50, .w = 280, .h = 2 * host.font.height }, .{ .text = message, .font = font });
        question.field = try panel.addField(.{ .x = 20, .y = 85, .w = 280, .h = 20 }, font, "", true);

        const ok = common.wingsText("OK");
        const cancel = common.wingsText("Cancel");
        const w = @max(font.width(ok) + ui.arrow.width(), font.width(cancel)) + 30;
        const place: render.Rect = .{ .x = 300 - w, .y = 124, .w = w, .h = 24 };
        question.ok = try panel.addButton(place, .{ .text = ok, .font = font, .picture = .{ ui.arrow, ui.pushed_arrow } }, .init(question, choose));
        const left: render.Rect = .{ .x = place.x - w - 10, .y = place.y, .w = w, .h = place.h };
        panel.on_enter = question.ok;
        panel.on_escape = try panel.addButton(left, .{ .text = cancel, .font = font }, .init(question, choose));
        question.dialog.finish();
        panel.setFocus(question.field);
    }

    fn choose(question: *Question, widget: *ui.Widget) void {
        question.accepted = widget == question.ok;
        question.dialog.done = true;
    }
};
