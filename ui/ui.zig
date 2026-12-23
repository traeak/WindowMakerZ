//! The widgets of the dialogs. They draw into an image in memory and get events
//! of their own type. Where the image is shown and where the events come from is
//! the business of the caller; nothing here knows about X.

const std = @import("std");
const builtin = @import("builtin");
const render = @import("render");
const draw = @import("draw.zig");
const pictures = @import("pictures.zig");
const Canvas = render.Canvas;
const Font = render.Font;
const Image = render.Image;
const Rect = render.Rect;

pub const Align = draw.Align;
pub const Relief = draw.Relief;
pub const Picture = pictures.Picture;
pub const colors = draw.colors;
pub const arrow = &pictures.arrow;
pub const pushed_arrow = &pictures.pushed_arrow;

const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

pub const Event = union(enum) {
    /// Of the first button of the mouse.
    press: Point,
    release: Point,
    motion: Point,
    key: Key,

    pub const Point = struct { x: i32, y: i32 };
    pub const Key = enum { enter, escape, other };
};

pub const Action = struct {
    context: *anyopaque,
    call: *const fn (context: *anyopaque, widget: *Widget) void,

    /// The function gets the context with its own type.
    pub fn init(context: anytype, comptime function: fn (@TypeOf(context), *Widget) void) Action {
        return .{ .context = @ptrCast(context), .call = struct {
            fn call(data: *anyopaque, widget: *Widget) void {
                function(@ptrCast(@alignCast(data)), widget);
            }
        }.call };
    }
};

pub const Widget = struct {
    panel: *Panel,
    place: Rect,
    kind: Kind,
    enabled: bool = true,
    action: ?Action = null,

    const Kind = union(enum) { label: Label, button: Button, line: Relief };

    pub fn setEnabled(widget: *Widget, enabled: bool) void {
        widget.enabled = enabled;
        widget.paint();
    }

    /// For buttons.
    pub fn isSelected(widget: *const Widget) bool {
        return widget.kind.button.selected;
    }

    /// Does what a click on it does.
    pub fn click(widget: *Widget) void {
        if (!widget.enabled) return;
        if (widget.action) |action| action.call(action.context, widget);
    }

    fn paint(widget: *Widget) void {
        const canvas = Canvas.init(widget.panel.image).clipped(widget.place);
        canvas.fill(widget.place, colors.gray);
        switch (widget.kind) {
            .label => |label| label.paint(canvas, widget.place),
            .button => |button| button.paint(canvas, widget.place, widget.enabled),
            .line => |relief| draw.drawRelief(canvas, widget.place, relief),
        }
        widget.panel.damage(widget.place);
    }
};

pub const Label = struct {
    text: []const u8 = "",
    font: *Font,
    alignment: Align = .left,
    wrap: bool = false,
    /// Instead of the text. The label keeps it.
    image: ?*Image = null,
    relief: Relief = .flat,

    fn paint(label: Label, canvas: Canvas, r: Rect) void {
        if (label.image) |image| {
            canvas.draw(image, r.x + @divTrunc(r.w - image.width, 2), r.y + @divTrunc(r.h - image.height, 2));
        } else {
            const text: draw.Text = .{ .string = label.text, .font = label.font, .alignment = label.alignment, .wrap = label.wrap };
            text.draw(canvas, inside(r, label.relief != .flat));
        }
        draw.drawRelief(canvas, r, label.relief);
    }
};

/// The space for text in a widget.
fn inside(r: Rect, has_edge: bool) Rect {
    return if (has_edge)
        .{ .x = r.x + 5, .y = r.y + 1, .w = r.w - 11, .h = r.h - 3 }
    else
        .{ .x = r.x + 4, .y = r.y, .w = r.w - 8, .h = r.h };
}

pub const Button = struct {
    kind: enum { command, @"switch" } = .command,
    text: []const u8,
    font: *Font,
    /// At the right, for commands. The second one is there while it is pushed.
    picture: ?[2]*const Picture = null,
    selected: bool = false,
    pushed: bool = false,

    fn paint(button: Button, canvas: Canvas, r: Rect, enabled: bool) void {
        var text: draw.Text = .{
            .string = button.text,
            .font = button.font,
            .color = if (enabled) colors.black else colors.dark_gray,
            .wrap = true,
        };
        switch (button.kind) {
            .command => {
                text.alignment = .center;
                const offset: i32 = @intFromBool(button.pushed);
                if (button.pushed) canvas.fill(r, colors.white);
                var place = inside(r, true);
                if (button.picture) |both| {
                    const picture = both[@intFromBool(button.pushed)];
                    const y = r.y + 1 + @divTrunc(r.h - 3 - picture.height(), 2);
                    picture.draw(canvas, r.x + r.w - picture.width() - 1 + offset, y + offset);
                    place.w -= picture.width() + 5;
                }
                place.x += offset;
                place.y += offset;
                text.draw(canvas, place);
                draw.drawRelief(canvas, r, if (button.pushed) .pushed else .raised);
            },
            .@"switch" => {
                const picture = if (button.selected) &pictures.switch_on else &pictures.switch_off;
                picture.draw(canvas, r.x, r.y + @divTrunc(r.h - picture.height(), 2));
                var place = inside(r, false);
                place.x += picture.width() + 5;
                place.w -= picture.width() + 5;
                text.draw(canvas, place);
            },
        }
    }
};

/// The contents of a window.
pub const Panel = struct {
    image: *Image,
    arena: std.heap.ArenaAllocator,
    widgets: std.ArrayList(*Widget) = .empty,
    /// The button that the mouse holds, even when it is not above it.
    held: ?*Widget = null,
    /// What has changed since somebody has asked.
    damaged: Rect = empty,
    /// The buttons that these keys press.
    on_enter: ?*Widget = null,
    on_escape: ?*Widget = null,

    const empty: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 };

    pub fn init(panel: *Panel, w: i32, h: i32) error{OutOfMemory}!void {
        const image = try Image.create(@intCast(w), @intCast(h), .rgb);
        image.fill(colors.gray);
        panel.* = .{ .image = image, .arena = .init(gpa) };
        panel.damage(.{ .x = 0, .y = 0, .w = w, .h = h });
    }

    pub fn deinit(panel: *Panel) void {
        for (panel.widgets.items) |widget| switch (widget.kind) {
            .label => |label| if (label.image) |image| image.release(),
            else => {},
        };
        panel.image.release();
        panel.arena.deinit();
    }

    fn add(panel: *Panel, place: Rect, kind: Widget.Kind) error{OutOfMemory}!*Widget {
        const widget = try panel.arena.allocator().create(Widget);
        widget.* = .{ .panel = panel, .place = place, .kind = kind };
        try panel.widgets.append(panel.arena.allocator(), widget);
        widget.paint();
        return widget;
    }

    /// The panel has its own copies of the texts.
    pub fn addLabel(panel: *Panel, place: Rect, label: Label) error{OutOfMemory}!*Widget {
        var own = label;
        own.text = try panel.arena.allocator().dupe(u8, label.text);
        return panel.add(place, .{ .label = own });
    }

    pub fn addButton(panel: *Panel, place: Rect, button: Button, action: ?Action) error{OutOfMemory}!*Widget {
        var own = button;
        own.text = try panel.arena.allocator().dupe(u8, button.text);
        const widget = try panel.add(place, .{ .button = own });
        widget.action = action;
        return widget;
    }

    pub fn addLine(panel: *Panel, place: Rect, relief: Relief) error{OutOfMemory}!*Widget {
        return panel.add(place, .{ .line = relief });
    }

    fn damage(panel: *Panel, r: Rect) void {
        const old = panel.damaged;
        if (old.isEmpty()) {
            panel.damaged = r;
            return;
        }
        const x = @min(old.x, r.x);
        const y = @min(old.y, r.y);
        panel.damaged = .{ .x = x, .y = y, .w = @max(old.x + old.w, r.x + r.w) - x, .h = @max(old.y + old.h, r.y + r.h) - y };
    }

    /// The part that has to be shown again.
    pub fn takeDamage(panel: *Panel) ?Rect {
        if (panel.damaged.isEmpty()) return null;
        defer panel.damaged = empty;
        return panel.damaged;
    }

    fn at(panel: *const Panel, point: Event.Point) ?*Widget {
        for (panel.widgets.items) |widget| if (widget.place.contains(point.x, point.y)) return widget;
        return null;
    }

    /// An action may destroy the panel only after this has returned.
    pub fn handle(panel: *Panel, event: Event) void {
        switch (event) {
            .press => |point| {
                const widget = panel.at(point) orelse return;
                if (widget.kind != .button or !widget.enabled) return;
                panel.held = widget;
                panel.push(widget, true);
            },
            .motion => |point| if (panel.held) |widget| panel.push(widget, widget.place.contains(point.x, point.y)),
            .release => {
                const widget = panel.held orelse return;
                panel.held = null;
                if (!widget.kind.button.pushed) return;
                widget.kind.button.pushed = false;
                widget.paint();
                widget.click();
            },
            .key => |key| switch (key) {
                .enter => if (panel.on_enter) |widget| widget.click(),
                .escape => if (panel.on_escape) |widget| widget.click(),
                .other => {},
            },
        }
    }

    fn push(panel: *Panel, widget: *Widget, pushed: bool) void {
        _ = panel;
        const button = &widget.kind.button;
        if (button.pushed == pushed) return;
        button.pushed = pushed;
        // It shows at once what a click does
        if (button.kind == .@"switch") button.selected = !button.selected;
        widget.paint();
    }
};

const testing = std.testing;

const Clicks = struct {
    count: usize = 0,

    fn note(clicks: *Clicks, _: *Widget) void {
        clicks.count += 1;
    }
};

test "buttons" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    var clicks: Clicks = .{};
    const action = Action.init(&clicks, Clicks.note);
    const command = try panel.addButton(.{ .x = 10, .y = 10, .w = 80, .h = 24 }, .{ .text = "OK", .font = font }, action);
    const box = try panel.addButton(.{ .x = 10, .y = 50, .w = 80, .h = 24 }, .{ .kind = .@"switch", .text = "Save", .font = font }, action);
    try testing.expect(panel.takeDamage() != null);
    try testing.expectEqual(null, panel.takeDamage());

    panel.handle(.{ .press = .{ .x = 20, .y = 20 } });
    try testing.expectEqual(command.place, panel.takeDamage().?);
    try testing.expectEqual(0, clicks.count);
    panel.handle(.{ .release = .{ .x = 20, .y = 20 } });
    try testing.expectEqual(1, clicks.count);

    // Not when the mouse leaves it
    panel.handle(.{ .press = .{ .x = 20, .y = 60 } });
    try testing.expect(box.isSelected());
    panel.handle(.{ .motion = .{ .x = 150, .y = 60 } });
    try testing.expect(!box.isSelected());
    panel.handle(.{ .release = .{ .x = 150, .y = 60 } });
    try testing.expectEqual(1, clicks.count);
    try testing.expect(!box.isSelected());

    // But when it comes back
    panel.handle(.{ .press = .{ .x = 20, .y = 60 } });
    panel.handle(.{ .motion = .{ .x = 150, .y = 60 } });
    panel.handle(.{ .motion = .{ .x = 20, .y = 60 } });
    panel.handle(.{ .release = .{ .x = 20, .y = 60 } });
    try testing.expectEqual(2, clicks.count);
    try testing.expect(box.isSelected());

    command.setEnabled(false);
    panel.on_enter = command;
    panel.handle(.{ .press = .{ .x = 20, .y = 20 } });
    panel.handle(.{ .release = .{ .x = 20, .y = 20 } });
    panel.handle(.{ .key = .enter });
    try testing.expectEqual(2, clicks.count);
    command.setEnabled(true);
    panel.handle(.{ .key = .enter });
    try testing.expectEqual(3, clicks.count);
}

test {
    _ = draw;
}
