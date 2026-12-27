//! The widgets of the dialogs. They draw into an image in memory and get events
//! of their own type. Where the image is shown and where the events come from is
//! the business of the caller; nothing here knows about X.

const std = @import("std");
const builtin = @import("builtin");
const render = @import("render");
const area_zig = @import("area.zig");
pub const bubble = @import("bubble.zig");
const draw = @import("draw.zig");
const field_zig = @import("field.zig");
const list_zig = @import("list.zig");
const pictures = @import("pictures.zig");
const popup_zig = @import("popup.zig");
const slider_zig = @import("slider.zig");
const tabs_zig = @import("tabs.zig");
const view_zig = @import("view.zig");
const Canvas = render.Canvas;
const Font = render.Font;
const Image = render.Image;
const Rect = render.Rect;

pub const Area = area_zig.Area;
pub const Tabs = tabs_zig.Tabs;
pub const View = view_zig.View;
pub const Align = draw.Align;
pub const Bubble = bubble.Bubble;
pub const Field = field_zig.Field;
pub const Key = field_zig.Key;
pub const List = list_zig.List;
pub const RowPainter = list_zig.RowPainter;
pub const PopUp = popup_zig.PopUp;
pub const Relief = draw.Relief;
pub const drawRelief = draw.drawRelief;
pub const Slider = slider_zig.Slider;
pub const Picture = pictures.Picture;
pub const Color = render.Color;
pub const colors = draw.colors;
pub const arrow = &pictures.arrow;
pub const pushed_arrow = &pictures.pushed_arrow;
pub const check_mark = &pictures.check_mark;
/// For buttons, which show the second one while they are pushed.
pub const up_arrow = [2]*const Picture{ &pictures.up, &pictures.pushed_up };
pub const down_arrow = [2]*const Picture{ &pictures.down, &pictures.pushed_down };

const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

/// A panel shows one of its pages. A widget can be on several of them.
pub const Pages = std.bit_set.IntegerBitSet(32);

pub fn onPage(page: usize) Pages {
    return onPages(&.{page});
}

pub fn onPages(numbers: []const usize) Pages {
    var pages: Pages = .empty;
    for (numbers) |page| pages.set(page);
    return pages;
}

pub const Event = union(enum) {
    /// Of the first button of the mouse.
    press: Point,
    release: Point,
    motion: Point,
    /// Of the second button.
    middle: Point,
    wheel: struct { x: i32, y: i32, up: bool, step: List.Step = .some },
    /// The time that `Panel.delay` returned is over.
    tick,
    key: Key,
    /// Whether the keys go to the window now.
    focus: bool,
    paste: []const u8,
    /// Something is selected in another program.
    selection_lost,

    pub const Point = struct {
        x: i32,
        y: i32,
        /// How many there were in a short time.
        clicks: u32 = 1,
    };
};

/// What the panel asks from its window.
pub const Host = struct {
    context: *anyopaque,
    /// Other programs may ask for the selection then.
    ownSelection: *const fn (context: *anyopaque) void,
    /// There will be a `paste` event with that of another program.
    requestSelection: *const fn (context: *anyopaque) void,
    /// Shows an image above everything. The place is relative to the panel; the
    /// result is where there was space for it.
    openMenu: *const fn (context: *anyopaque, image: *Image, place: Rect) Rect,
    updateMenu: *const fn (context: *anyopaque, image: *Image, part: Rect) void,
    closeMenu: *const fn (context: *anyopaque) void,
    /// Moves the image if a part of it is outside of the screen and the mouse,
    /// which is at this place of the panel, wants to go there. The result is how
    /// far, and there is a `tick` event for the next step unless it is 0.
    scrollMenu: ?*const fn (context: *anyopaque, place: Rect, y: i32) i32 = null,
};

/// Gets the keys before the field does. Those for which it returns true do not
/// reach it.
pub const KeyFilter = struct {
    context: *anyopaque,
    call: *const fn (context: *anyopaque, widget: *Widget, key: Key) bool,
};

pub const PanelKeyFilter = struct {
    context: *anyopaque,
    call: *const fn (context: *anyopaque, key: Key) bool,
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
    /// Of a field, it is for changes by the user.
    action: ?Action = null,
    /// Of a field, when the user has finished it: with a key or by going somewhere else.
    on_finished: ?Action = null,
    key_filter: ?KeyFilter = null,
    /// Of a list, for a double click on a row.
    on_double: ?Action = null,
    /// Only visible while the panel shows one of these.
    pages: ?Pages = null,
    /// Its place changes when this scrolls, and it is visible only there.
    area: ?*Widget = null,
    /// Never visible as long as it is set.
    hidden: bool = false,
    /// What the host shows when the mouse rests on it. It has to stay valid.
    hint: []const u8 = "",

    const Kind = union(enum) { label: Label, button: Button, line: Relief, bar: render.Color, frame: Frame, field: Field, popup: PopUp, list: List, slider: Slider, drawing: Drawing, tabs: Tabs, area: Area, view: View };

    pub fn isVisible(widget: *const Widget) bool {
        if (widget.hidden) return false;
        const pages = widget.pages orelse return true;
        return pages.isSet(widget.panel.page);
    }

    /// Its place, or what an area shows of it.
    fn visiblePart(widget: *const Widget) Rect {
        const area = widget.area orelse return widget.place;
        return widget.place.intersect(area.kind.area.viewport(area.place));
    }

    /// Other widgets are on it.
    fn isContainer(widget: *const Widget) bool {
        return widget.kind == .frame or widget.kind == .tabs or widget.kind == .area;
    }

    /// Makes an area scroll.
    fn scrollTo(widget: *Widget, offset: i32) void {
        const area = &widget.kind.area;
        const distance = offset - area.offset;
        if (distance == 0) return;
        area.offset = offset;
        for (widget.panel.widgets.items) |other| if (other.area == widget) {
            other.place = area.moved(other.place, distance);
        };
        widget.paint();
    }

    /// Makes the area around it scroll until it is visible.
    fn reveal(widget: *Widget) void {
        const around = widget.area orelse return;
        const area = &around.kind.area;
        const offset = area.revealing(around.place, widget.place);
        if (offset == area.offset) return;
        area.scroller.position = null;
        around.scrollTo(offset);
    }

    pub fn setEnabled(widget: *Widget, enabled: bool) void {
        widget.enabled = enabled;
        widget.paint();
    }

    /// For buttons.
    pub fn isSelected(widget: *const Widget) bool {
        return widget.kind.button.selected;
    }

    pub fn setSelected(widget: *Widget, selected: bool) void {
        widget.kind.button.selected = selected;
        widget.paint();
    }

    /// For radio buttons: the others of the group are not selected any more.
    pub fn select(widget: *Widget) void {
        const group = widget.kind.button.group;
        for (widget.panel.widgets.items) |other| {
            if (other == widget or !std.meta.eql(other.pages, widget.pages) or other.kind != .button) continue;
            const button = other.kind.button;
            if (button.kind == .radio and button.group == group and button.selected) other.setSelected(false);
        }
        widget.setSelected(true);
    }

    /// For labels and buttons. It has to stay valid.
    pub fn setLabel(widget: *Widget, new: []const u8) void {
        switch (widget.kind) {
            .label => |*label| label.text = new,
            .button => |*button| button.text = new,
            else => unreachable,
        }
        widget.paint();
    }

    /// For frames. It has to stay valid. What is inside does not have to be painted again.
    pub fn setTitle(widget: *Widget, new: []const u8) void {
        const frame = &widget.kind.frame;
        frame.title = new;
        if (!widget.isVisible()) return;
        const place = widget.place;
        const strip: Rect = .{ .x = place.x, .y = place.y, .w = place.w, .h = frame.font.height };
        const canvas = Canvas.init(widget.panel.image).clipped(strip);
        canvas.fill(strip, colors.gray);
        frame.paint(canvas, place);
        widget.panel.damage(strip);
    }

    /// For fields. Valid until it changes.
    pub fn text(widget: *const Widget) []const u8 {
        return widget.kind.field.text.items;
    }

    pub fn setText(widget: *Widget, new: []const u8) error{OutOfMemory}!void {
        try widget.kind.field.setText(widget.place, new);
        widget.paint();
    }

    /// The panel does not close it.
    pub fn setFont(widget: *Widget, font: *Font) void {
        widget.kind.field.font = font;
        widget.paint();
    }

    /// For fields.
    pub fn selectAll(widget: *Widget) void {
        widget.selectFrom(0);
    }

    /// For fields. The cursor goes to the end.
    pub fn selectFrom(widget: *Widget, place: usize) void {
        const field = &widget.kind.field;
        field.setCursor(widget.place, field.text.items.len);
        field.anchor = place;
        widget.paint();
    }

    pub fn setCursor(widget: *Widget, place: usize) void {
        widget.kind.field.setCursor(widget.place, place);
        widget.paint();
    }

    /// For lists.
    pub fn selectedRow(widget: *const Widget) ?[]const u8 {
        const list = &widget.kind.list;
        return if (list.selected) |row| list.rows.items[row] else null;
    }

    /// For labels, views, and what is behind the knob of a slider. The widget keeps the image.
    pub fn setImage(widget: *Widget, image: ?*Image) void {
        const place = switch (widget.kind) {
            .label => |*label| &label.image,
            .slider => |*slider| &slider.image,
            .view => |*view| {
                view.set(widget.place, image);
                return widget.paint();
            },
            else => unreachable,
        };
        if (place.*) |old| old.release();
        place.* = image;
        widget.paint();
    }

    /// For buttons with images. The button keeps this one.
    pub fn setButtonImage(widget: *Widget, image: ?*Image) void {
        const images = &widget.kind.button.images.?;
        if (images.normal) |old| old.release();
        images.normal = image;
        widget.paint();
    }

    /// For pop-up buttons.
    pub fn choice(widget: *const Widget) usize {
        return widget.kind.popup.selected;
    }

    pub fn choose(widget: *Widget, index: usize) void {
        widget.kind.popup.selected = index;
        widget.paint();
    }

    /// For pop-up buttons. The panel has its own copy of the text.
    pub fn insertItem(widget: *Widget, index: usize, item: PopUp.Item) error{OutOfMemory}!void {
        const popup = &widget.kind.popup;
        const arena = widget.panel.arena.allocator();
        const items = try arena.alloc(PopUp.Item, popup.items.len + 1);
        @memcpy(items[0..index], popup.items[0..index]);
        items[index] = .{ .text = try arena.dupe(u8, item.text), .enabled = item.enabled };
        @memcpy(items[index + 1 ..], popup.items[index..]);
        popup.items = items;
        if (popup.items.len > 1 and popup.selected >= index) popup.selected += 1;
        widget.paint();
    }

    /// Something else has to be chosen if it is the one that is.
    pub fn removeItem(widget: *Widget, index: usize) void {
        const popup = &widget.kind.popup;
        std.debug.assert(popup.title != null or popup.selected != index);
        std.mem.copyForwards(PopUp.Item, popup.items[index..], popup.items[index + 1 ..]);
        popup.items.len -= 1;
        if (popup.selected > index) popup.selected -= 1;
        widget.paint();
    }

    pub fn enableItem(widget: *Widget, index: usize, enabled: bool) void {
        widget.kind.popup.items[index].enabled = enabled;
        widget.paint();
    }

    /// For sliders.
    pub fn value(widget: *const Widget) i32 {
        return widget.kind.slider.value;
    }

    /// The nearest one that is possible.
    pub fn setValue(widget: *Widget, new: i32) void {
        widget.kind.slider.set(new);
        widget.paint();
    }

    fn chooseNeighbour(widget: *Widget, up: bool) void {
        if (!widget.enabled) return;
        widget.choose(widget.kind.popup.neighbour(up) orelse return);
        widget.click();
    }

    /// Does what a click on it does.
    pub fn click(widget: *Widget) void {
        if (!widget.enabled) return;
        if (widget.action) |action| action.call(action.context, widget);
    }

    fn finish(widget: *Widget) void {
        if (widget.on_finished) |action| action.call(action.context, widget);
    }

    /// Has to be called after its properties have been changed.
    pub fn paint(widget: *Widget) void {
        if (!widget.isVisible()) return;
        const part = widget.visiblePart();
        if (part.isEmpty()) return;
        const canvas = Canvas.init(widget.panel.image).clipped(part);
        canvas.fill(widget.place, colors.gray);
        switch (widget.kind) {
            .label => |label| label.paint(canvas, widget.place),
            .button => |button| button.paint(canvas, widget.place, widget.enabled),
            .line => |relief| draw.drawRelief(canvas, widget.place, relief),
            .bar => |color| canvas.fill(widget.place, color),
            .frame => |frame| frame.paint(canvas, widget.place),
            .field => |*field| field.paint(canvas, widget.place),
            .popup => |popup| popup.paint(canvas, widget.place, widget.enabled),
            .list => |*list| list.paint(canvas, widget.place),
            .slider => |slider| slider.paint(canvas, widget.place),
            .drawing => |drawing| drawing.paint(drawing.context, canvas, widget.place),
            .tabs => |tabs| tabs.paint(canvas, widget.place, widget.panel.page),
            .view => |view| view.paint(canvas, widget.place),
            .area => |area| {
                area.paint(canvas, widget.place);
                for (widget.panel.widgets.items) |other| if (other.area == widget) other.paint();
            },
        }
        widget.panel.damage(part);
    }
};

pub const Label = struct {
    text: []const u8 = "",
    font: *Font,
    alignment: Align = .left,
    wrap: bool = false,
    color: render.Color = colors.black,
    background: render.Color = colors.gray,
    /// Instead of the text. The label keeps it.
    image: ?*Image = null,
    relief: Relief = .flat,

    fn paint(label: Label, canvas: Canvas, r: Rect) void {
        canvas.fill(r, label.background);
        if (label.image) |image| {
            canvas.draw(image, r.x + @divTrunc(r.w - image.width, 2), r.y + @divTrunc(r.h - image.height, 2));
        } else {
            const drawn: draw.Text = .{ .string = label.text, .font = label.font, .alignment = label.alignment, .wrap = label.wrap, .color = label.color };
            drawn.draw(canvas, inside(r, label.relief != .flat));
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

/// A widget that only one program needs.
pub const Drawing = struct {
    context: *anyopaque,
    /// The place is gray before.
    paint: *const fn (context: *anyopaque, canvas: Canvas, place: Rect) void,
    /// The first button of the mouse.
    press: ?Handler = null,
    /// The mouse has moved while it holds the widget, also outside of it.
    drag: ?Handler = null,
    release: ?Handler = null,

    pub const Handler = *const fn (context: *anyopaque, widget: *Widget, point: Event.Point) void;
};

/// Around other widgets, which have to come after it.
pub const Frame = struct {
    title: []const u8,
    font: *Font,
    color: render.Color = colors.black,

    fn paint(frame: Frame, canvas: Canvas, r: Rect) void {
        const h = if (frame.title.len > 0) frame.font.height else 0;
        const top = @divTrunc(h, 2);
        draw.drawRelief(canvas, .{ .x = r.x, .y = r.y + top, .w = r.w, .h = r.h - top }, .groove);
        if (frame.title.len == 0) return;
        const w = frame.font.width(frame.title);
        const x = r.x + @divFloor(r.w - w, 2);
        canvas.fill(.{ .x = x, .y = r.y, .w = w, .h = h }, colors.gray);
        canvas.text(frame.font, x, r.y, frame.title, frame.color);
    }
};

pub const Button = struct {
    /// Only one of the radio buttons of a group on a page is selected.
    kind: enum { command, @"switch", radio } = .command,
    group: usize = 0,
    text: []const u8,
    font: *Font,
    /// At the right, or in the middle if there is no text, for commands. The second one is there while
    /// it is pushed.
    picture: ?[2]*const Picture = null,
    /// Of a switch or radio button, instead of the usual one. There is no text
    /// then, except below an image with the edge `sunken`. A command has its text below too.
    images: ?Images = null,
    selected: bool = false,
    pushed: bool = false,
    was_selected: bool = false,

    /// The button keeps them.
    pub const Images = struct {
        normal: ?*Image,
        /// Null is for the other one. A command shows it while it is pushed.
        selected: ?*Image = null,
        edge: Edge = .none,

        /// How it looks while it is selected: white, or as if it was pushed.
        pub const Edge = enum { none, white, sunken };

        fn paint(images: Images, canvas: Canvas, r: Rect, button: Button, enabled: bool) void {
            if (images.edge == .white and button.selected) canvas.fill(r, colors.white);
            const is_command = button.kind == .command;
            if (is_command and button.pushed) canvas.fill(r, colors.white);
            const is_down = if (is_command) button.pushed else images.edge == .sunken and (button.selected or button.pushed);
            const offset: i32 = @intFromBool(is_down);
            const other = if (button.selected or is_command and button.pushed) images.selected else null;
            var place = inside(r, true);
            if (other orelse images.normal) |image| {
                const x = r.x + @divTrunc(r.w - image.width, 2) + offset;
                if (button.text.len == 0) {
                    const y = r.y + @divTrunc(r.h - image.height, 2) + offset;
                    if (enabled or !is_command) canvas.draw(image, x, y) else drawHalf(canvas, image, x, y);
                } else {
                    if (enabled) canvas.draw(image, x, place.y + offset) else drawHalf(canvas, image, x, place.y);
                    place.y = r.y + image.height;
                    place.h -= image.height;
                }
            }
            place.x += offset;
            place.y += offset;
            const text: draw.Text = .{ .string = button.text, .font = button.font, .alignment = .center, .wrap = true, .color = if (enabled) colors.black else colors.dark_gray };
            text.draw(canvas, place);
            draw.drawRelief(canvas, r, if (is_command) if (button.pushed) .pushed else .raised else switch (images.edge) {
                .none => .flat,
                .white => .raised,
                .sunken => if (button.pushed) .pushed else if (button.selected) .sunken else .raised,
            });
        }

        /// Every other pixel.
        fn drawHalf(canvas: Canvas, image: *const Image, x: i32, y: i32) void {
            var j: i32 = 0;
            while (j < image.height) : (j += 1) {
                var i: i32 = @mod(j + 1, 2);
                while (i < image.width) : (i += 2) canvas.clipped(.{ .x = x + i, .y = y + j, .w = 1, .h = 1 }).draw(image, x, y);
            }
        }

        fn release(images: Images) void {
            if (images.normal) |image| image.release();
            if (images.selected) |image| image.release();
        }
    };

    fn paint(button: Button, canvas: Canvas, r: Rect, enabled: bool) void {
        if (button.images) |images| return images.paint(canvas, r, button, enabled);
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
                    if (button.text.len == 0) {
                        picture.draw(canvas, r.x + @divTrunc(r.w - picture.width(), 2) + offset, r.y + @divTrunc(r.h - picture.height(), 2) + offset);
                    } else {
                        const y = r.y + 1 + @divTrunc(r.h - 3 - picture.height(), 2);
                        picture.draw(canvas, r.x + r.w - picture.width() - 1 + offset, y + offset);
                    }
                    place.w -= picture.width() + 5;
                }
                place.x += offset;
                place.y += offset;
                text.draw(canvas, place);
                draw.drawRelief(canvas, r, if (button.pushed) .pushed else .raised);
            },
            .@"switch", .radio => {
                const both: [2]*const Picture = if (button.kind == .radio)
                    .{ &pictures.radio_off, &pictures.radio_on }
                else
                    .{ &pictures.switch_off, &pictures.switch_on };
                const picture = both[@intFromBool(button.selected)];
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
    /// What the mouse holds, even when it is not above it.
    held: ?*Widget = null,
    /// Whether it does so with the second button.
    held_by_middle: bool = false,
    /// The field that gets the keys.
    focus: ?*Widget = null,
    /// Of the pop-up button that the mouse holds.
    menu: ?popup_zig.Menu = null,
    /// Whether the window has them.
    has_keys: bool = false,
    host: ?Host = null,
    /// What has changed since somebody has asked.
    damaged: Rect = empty,
    /// The buttons that these keys press.
    on_enter: ?*Widget = null,
    on_escape: ?*Widget = null,
    /// The pop-up button that the arrows change.
    on_arrows: ?*Widget = null,
    /// Gets the keys that no widget wants, before the ones above.
    key_filter: ?PanelKeyFilter = null,
    /// The mouse is above it.
    hovered: ?*Widget = null,
    /// Whether a list gets the keys as soon as the mouse is above it, also if a field had them.
    lists_take_keys: bool = false,
    /// Whether a field gets the keys as soon as its page is visible, if no other one has them.
    pages_take_keys: bool = true,
    /// The one that is visible.
    page: usize = 0,
    /// Where new widgets go, null is for all pages.
    adding_to: ?Pages = null,
    /// The area to which new widgets belong. Their places are where they are before it scrolls.
    adding_in: ?*Widget = null,

    const empty: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 };

    pub fn init(panel: *Panel, w: i32, h: i32) error{OutOfMemory}!void {
        const image = try Image.create(@intCast(w), @intCast(h), .rgb);
        image.fill(colors.gray);
        panel.* = .{ .image = image, .arena = .init(gpa) };
        panel.damage(.{ .x = 0, .y = 0, .w = w, .h = h });
    }

    /// The widgets stay where they are.
    pub fn resize(panel: *Panel, w: i32, h: i32) error{OutOfMemory}!void {
        const image = try Image.create(@intCast(w), @intCast(h), .rgb);
        image.fill(colors.gray);
        panel.image.release();
        panel.image = image;
        panel.damaged = .{ .x = 0, .y = 0, .w = w, .h = h };
        for (panel.widgets.items) |widget| widget.paint();
    }

    pub fn deinit(panel: *Panel) void {
        panel.closeMenu();
        for (panel.widgets.items) |widget| switch (widget.kind) {
            .label => |label| if (label.image) |image| image.release(),
            .button => |button| if (button.images) |images| images.release(),
            .field => |*field| field.deinit(),
            .list => |*list| list.deinit(),
            .slider => |slider| if (slider.image) |image| image.release(),
            .view => |view| if (view.image) |image| image.release(),
            else => {},
        };
        panel.image.release();
        panel.arena.deinit();
    }

    fn add(panel: *Panel, place: Rect, kind: Widget.Kind) error{OutOfMemory}!*Widget {
        const widget = try panel.arena.allocator().create(Widget);
        widget.* = .{ .panel = panel, .place = place, .kind = kind, .pages = panel.adding_to, .area = panel.adding_in };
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

    pub fn addBar(panel: *Panel, place: Rect, color: render.Color) error{OutOfMemory}!*Widget {
        return panel.add(place, .{ .bar = color });
    }

    pub fn addFrame(panel: *Panel, place: Rect, title: []const u8, font: *Font) error{OutOfMemory}!*Widget {
        return panel.add(place, .{ .frame = .{ .title = try panel.arena.allocator().dupe(u8, title), .font = font } });
    }

    pub fn addPopUp(panel: *Panel, place: Rect, popup: PopUp, action: ?Action) error{OutOfMemory}!*Widget {
        var own = popup;
        own.items = try panel.arena.allocator().dupe(PopUp.Item, popup.items);
        for (own.items) |*item| item.text = try panel.arena.allocator().dupe(u8, item.text);
        if (popup.title) |title| own.title = try panel.arena.allocator().dupe(u8, title);
        const widget = try panel.add(place, .{ .popup = own });
        widget.action = action;
        return widget;
    }

    /// The action is for changes by the user.
    pub fn addSlider(panel: *Panel, place: Rect, slider: Slider, action: ?Action) error{OutOfMemory}!*Widget {
        const widget = try panel.add(place, .{ .slider = slider });
        widget.action = action;
        return widget;
    }

    pub fn addDrawing(panel: *Panel, place: Rect, drawing: Drawing) error{OutOfMemory}!*Widget {
        return panel.add(place, .{ .drawing = drawing });
    }

    /// Each tab shows a page of the panel, from the first one on. What is on the pages has to come after it.
    /// Its action is for a page that the user chooses.
    pub fn addTabs(panel: *Panel, place: Rect, font: *Font, labels: []const []const u8) error{OutOfMemory}!*Widget {
        const own = try panel.arena.allocator().dupe([]const u8, labels);
        for (own) |*label| label.* = try panel.arena.allocator().dupe(u8, label.*);
        return panel.add(place, .{ .tabs = .{ .font = font, .labels = own } });
    }

    /// It is empty until it gets an image.
    pub fn addView(panel: *Panel, place: Rect) error{OutOfMemory}!*Widget {
        return panel.add(place, .{ .view = .{} });
    }

    /// The widgets that belong there come after it, with `adding_in`.
    pub fn addArea(panel: *Panel, place: Rect, area: Area) error{OutOfMemory}!*Widget {
        return panel.add(place, .{ .area = area });
    }

    /// The action is for a row that the user chooses.
    pub fn addList(panel: *Panel, place: Rect, list: List, action: ?Action) error{OutOfMemory}!*Widget {
        const widget = try panel.add(place, .{ .list = list });
        widget.action = action;
        return widget;
    }

    /// The first one that can be changed gets the keys.
    pub fn addField(panel: *Panel, place: Rect, font: *Font, text: []const u8, editable: bool) error{OutOfMemory}!*Widget {
        const widget = try panel.add(place, .{ .field = .{ .font = font, .editable = editable } });
        try widget.setText(text);
        if (panel.focus == null and editable and widget.isVisible()) panel.setFocus(widget);
        return widget;
    }

    pub fn showPage(panel: *Panel, page: usize) void {
        if (panel.page == page) return;
        const canvas: Canvas = .init(panel.image);
        for (panel.widgets.items) |widget| if (widget.pages != null and widget.isVisible()) {
            const part = widget.visiblePart();
            canvas.fill(part, colors.gray);
            panel.damage(part);
        };
        panel.page = page;
        panel.hovered = null;
        if (panel.focus) |widget| if (!widget.isVisible()) {
            panel.focus = null;
            panel.updateFocus(widget);
        };
        for (panel.widgets.items) |widget| {
            if (widget.pages != null or widget.kind == .tabs) widget.paint();
            if (panel.pages_take_keys and panel.focus == null and widget.isVisible() and widget.kind == .field and widget.kind.field.editable) panel.setFocus(widget);
        }
    }

    pub fn hasFields(panel: *const Panel) bool {
        for (panel.widgets.items) |widget| if (widget.kind == .field and widget.kind.field.editable) return true;
        return false;
    }

    /// The widget there, or else the frame around, if it has a hint.
    pub fn hintAt(panel: *const Panel, point: Event.Point) ?*Widget {
        const direct = panel.at(point);
        const found = if (direct != null and !direct.?.isContainer()) direct.? else for (panel.widgets.items) |widget| {
            if (widget.kind == .frame and widget.isVisible() and widget.visiblePart().contains(point.x, point.y)) break widget;
        } else return null;
        return if (found.hint.len > 0) found else null;
    }

    pub fn setFocus(panel: *Panel, widget: *Widget) void {
        const old = panel.focus;
        panel.focus = widget;
        panel.updateFocus(widget);
        const other = old orelse return;
        if (other == widget) return;
        panel.updateFocus(other);
        other.finish();
    }

    /// No field gets the keys until the user chooses one.
    pub fn removeFocus(panel: *Panel) void {
        const widget = panel.focus orelse return;
        panel.focus = null;
        panel.updateFocus(widget);
    }

    /// For an action after which there may be no `release` event.
    pub fn releaseMouse(panel: *Panel) void {
        panel.held = null;
    }

    /// The field after this one that can be changed.
    fn focusNext(panel: *Panel, backwards: bool) void {
        const focus = panel.focus orelse return;
        const widgets = panel.widgets.items;
        var i = std.mem.findScalar(*Widget, widgets, focus).?;
        while (true) {
            i = if (backwards) (i + widgets.len - 1) % widgets.len else (i + 1) % widgets.len;
            const widget = widgets[i];
            if (widget == focus) return;
            if (widget.isVisible() and widget.kind == .field and widget.kind.field.editable) {
                widget.reveal();
                return panel.setFocus(widget);
            }
        }
    }

    fn updateFocus(panel: *Panel, widget: *Widget) void {
        const field = &widget.kind.field;
        field.focused = panel.has_keys and panel.focus == widget;
        if (field.focused) field.showCursor(widget.place);
        field.cursor_on = true;
        widget.paint();
    }

    pub const blink_on_ms = 600;
    const blink_off_ms = 300;

    /// Has to be called again after the time that it returns, as long as the
    /// window has the keys.
    pub fn blink(panel: *Panel) c_int {
        const widget = panel.focus orelse return blink_on_ms;
        const field = &widget.kind.field;
        field.cursor_on = !field.cursor_on;
        widget.paint();
        return if (field.cursor_on) blink_on_ms else blink_off_ms;
    }

    pub const Pointer = enum { normal, text };

    pub fn pointerAt(panel: *const Panel, point: Event.Point) Pointer {
        const widget = panel.held orelse panel.at(point) orelse return .normal;
        return if (widget.kind == .field) .text else .normal;
    }

    pub fn selectedText(panel: *const Panel) []const u8 {
        const widget = panel.focus orelse return "";
        return widget.kind.field.selected();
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

    /// What is on tabs or in an area comes before them.
    fn at(panel: *const Panel, point: Event.Point) ?*Widget {
        var around: ?*Widget = null;
        for (panel.widgets.items) |widget| {
            if (widget.kind == .frame or !widget.isVisible() or !widget.visiblePart().contains(point.x, point.y)) continue;
            if (!widget.isContainer()) return widget;
            around = widget;
        }
        return around;
    }

    /// An action may destroy the panel only after this has returned.
    pub fn handle(panel: *Panel, event: Event) error{OutOfMemory}!void {
        switch (event) {
            .press => |point| {
                const widget = panel.at(point) orelse return;
                if (!widget.enabled) return;
                panel.held_by_middle = false;
                switch (widget.kind) {
                    .button => panel.push(widget, true),
                    .field => |*field| {
                        if (!field.editable) return;
                        // First, as what happens to the other field may release it
                        panel.held = widget;
                        panel.setFocus(widget);
                        field.click(widget.place, point.x, point.clicks);
                        return widget.paint();
                    },
                    .popup => |*popup| {
                        var menu: popup_zig.Menu = try .open(popup, widget.place);
                        if (panel.host) |host| menu.place = host.openMenu(host.context, menu.image, menu.place);
                        panel.menu = menu;
                    },
                    .list => |*list| {
                        const again = list.press(widget.place, point.x, point.y, false);
                        widget.paint();
                        panel.held = widget;
                        if (again and point.clicks > 1) if (widget.on_double) |action| action.call(action.context, widget);
                        return;
                    },
                    .slider => return panel.pressSlider(widget, point, false),
                    .drawing => |drawing| {
                        // First, as this may let go of it
                        if (drawing.drag != null or drawing.release != null) panel.held = widget;
                        if (drawing.press) |press| press(drawing.context, widget, point);
                        return;
                    },
                    .tabs => |tabs| {
                        const page = tabs.at(widget.place, panel.page, point.x, point.y) orelse return;
                        if (page == panel.page) return;
                        panel.showPage(page);
                        return widget.click();
                    },
                    .view => |*view| {
                        view.press(widget.place, point.x, point.y, false);
                        widget.paint();
                    },
                    .area => |*area| {
                        if (area.press(widget.place, point.x, point.y, false)) |offset| widget.scrollTo(offset);
                        widget.paint();
                    },
                    .label, .line, .bar, .frame => return,
                }
                panel.held = widget;
            },
            .motion => |point| if (panel.held == null) {
                panel.hovered = panel.at(point);
                if (panel.lists_take_keys) if (panel.hovered) |widget| if (widget.kind == .list) panel.removeFocus();
            } else if (panel.held) |widget| switch (widget.kind) {
                .button => panel.push(widget, widget.place.contains(point.x, point.y)),
                .field => |*field| if (point.clicks == 1) {
                    field.drag(widget.place, point.x);
                    widget.paint();
                },
                .list => |*list| {
                    list.drag(widget.place, point.x, point.y);
                    widget.paint();
                },
                .popup => {
                    panel.moveMenu(point);
                    panel.scrollMenu();
                },
                .slider => |*slider| if (slider.drag(widget.place, point.x, point.y)) {
                    widget.paint();
                    if (slider.continuous) widget.click();
                },
                .area => |*area| {
                    if (area.drag(widget.place, point.x, point.y)) |offset| widget.scrollTo(offset);
                    widget.paint();
                },
                .view => |*view| {
                    view.drag(widget.place, point.x, point.y);
                    widget.paint();
                },
                .drawing => |drawing| if (drawing.drag) |drag| drag(drawing.context, widget, point),
                .label, .line, .bar, .frame, .tabs => unreachable,
            },
            .tick => {
                const widget = panel.held orelse return;
                switch (widget.kind) {
                    .list => |*list| {
                        list.tick(widget.place);
                        widget.paint();
                    },
                    .popup => panel.scrollMenu(),
                    .area => |*area| if (area.tick(widget.place)) |offset| widget.scrollTo(offset),
                    .view => |*view| {
                        view.tick(widget.place);
                        widget.paint();
                    },
                    else => {},
                }
            },
            .release => |point| {
                const widget = panel.held orelse return;
                panel.held = null;
                switch (widget.kind) {
                    .field => return panel.offerSelection(),
                    .button => |*button| {
                        if (!button.pushed) return;
                        button.pushed = false;
                        if (button.kind == .radio) widget.select() else widget.paint();
                    },
                    .popup => |popup| {
                        const menu = panel.menu orelse return;
                        const chosen = menu.highlighted;
                        panel.closeMenu();
                        const index = chosen orelse return;
                        if (!popup.items[index].enabled) return;
                        widget.choose(index);
                    },
                    .list => |*list| {
                        const chosen = list.release();
                        widget.paint();
                        if (!chosen) return;
                    },
                    .slider => |*slider| {
                        slider.dragging = false;
                        if (slider.continuous) return;
                    },
                    .area => |*area| {
                        area.scroller.release();
                        return widget.paint();
                    },
                    .view => |*view| {
                        view.release();
                        return widget.paint();
                    },
                    .drawing => |drawing| {
                        if (drawing.release) |release| release(drawing.context, widget, point);
                        return;
                    },
                    .label, .line, .bar, .frame, .tabs => unreachable,
                }
                widget.click();
            },
            .middle => |point| {
                const widget = panel.at(point) orelse return;
                if (widget.enabled and panel.held == null) switch (widget.kind) {
                    .slider => {
                        panel.held_by_middle = true;
                        return panel.pressSlider(widget, point, true);
                    },
                    .list => |*list| {
                        panel.held_by_middle = true;
                        panel.held = widget;
                        _ = list.press(widget.place, point.x, point.y, true);
                        return widget.paint();
                    },
                    .view => |*view| {
                        panel.held_by_middle = true;
                        panel.held = widget;
                        view.press(widget.place, point.x, point.y, true);
                        return widget.paint();
                    },
                    .area => |*area| {
                        panel.held_by_middle = true;
                        panel.held = widget;
                        if (area.press(widget.place, point.x, point.y, true)) |offset| widget.scrollTo(offset);
                        return widget.paint();
                    },
                    else => {},
                };
                if (widget.kind != .field or !widget.kind.field.editable) return;
                panel.setFocus(widget);
                if (panel.host) |host| host.requestSelection(host.context);
            },
            .wheel => |wheel| {
                if (panel.held != null) return;
                const widget = panel.at(.{ .x = wheel.x, .y = wheel.y }) orelse return;
                // Above everything that is in an area
                const area = if (widget.kind == .area) widget else widget.area;
                if (area != null and area.?.kind.area.takesWheel(area.?.place, wheel.x, wheel.y)) {
                    const around = area.?;
                    const step: Area.WheelStep = switch (wheel.step) {
                        .some => .some,
                        .line => .little,
                        .page => .page,
                    };
                    return around.scrollTo(around.kind.area.wheel(around.place, wheel.x, wheel.y, wheel.up, step));
                }
                switch (widget.kind) {
                    .popup => widget.chooseNeighbour(wheel.up),
                    .list => |*list| {
                        list.wheel(widget.place, wheel.up, wheel.step);
                        widget.paint();
                    },
                    .slider => |*slider| if (widget.enabled and (slider.wheel(wheel.up) or !slider.continuous)) {
                        widget.paint();
                        widget.click();
                    },
                    .view => |*view| {
                        view.wheel(widget.place, wheel.x, wheel.y, wheel.up, wheel.step);
                        widget.paint();
                    },
                    else => {},
                }
            },
            .paste => |text| {
                const widget = panel.focus orelse return;
                const field = &widget.kind.field;
                field.unselect();
                const before = field.changes;
                try field.insert(widget.place, text);
                widget.paint();
                if (field.changes != before) widget.click();
            },
            .selection_lost => {
                const widget = panel.focus orelse return;
                widget.kind.field.unselect();
                widget.paint();
            },
            .focus => |has_keys| {
                panel.has_keys = has_keys;
                const widget = panel.focus orelse return;
                panel.updateFocus(widget);
                if (!has_keys) widget.finish();
            },
            .key => |key| {
                if (panel.menu != null) return;
                if (panel.focus) |widget| {
                    if (widget.key_filter) |filter| if (filter.call(filter.context, widget, key)) return;
                    const field = &widget.kind.field;
                    const before = field.changes;
                    if (try field.press(widget.place, key)) {
                        field.cursor_on = true;
                        widget.paint();
                        panel.offerSelection();
                        if (field.changes != before) widget.click();
                        return;
                    }
                } else if (panel.hovered) |widget| if (widget.kind == .list) {
                    if (widget.kind.list.key(widget.place, key)) {
                        widget.paint();
                        return widget.click();
                    }
                };
                if (key.symbol == .enter or key.symbol == .escape) if (panel.focus) |widget| widget.finish();
                if (panel.key_filter) |filter| if (filter.call(filter.context, key)) return;
                switch (key.symbol) {
                    .tab => panel.focusNext(key.shift),
                    .enter => if (panel.on_enter) |widget| widget.click(),
                    .escape => if (panel.on_escape) |widget| widget.click(),
                    .up, .down => if (panel.on_arrows) |widget| widget.chooseNeighbour(key.symbol == .up),
                    else => {},
                }
            },
        }
    }

    /// After how much time there has to be a `tick` event, in ms.
    pub fn delay(panel: *const Panel) ?c_int {
        const widget = panel.held orelse return null;
        return switch (widget.kind) {
            .list => |*list| list.delay(),
            .area => |area| area.scroller.delay(),
            .view => |view| view.delay(),
            .popup => if (panel.menu != null and panel.menu.?.scrolls) 10 else null,
            else => null,
        };
    }

    fn pressSlider(panel: *Panel, widget: *Widget, point: Event.Point, jump: bool) void {
        panel.held = widget;
        const slider = &widget.kind.slider;
        if (!slider.press(widget.place, point.x, point.y, jump)) return;
        widget.paint();
        if (slider.continuous) widget.click();
    }

    fn moveMenu(panel: *Panel, point: Event.Point) void {
        const menu = if (panel.menu) |*open| open else return;
        for (menu.move(point.x, point.y)) |changed| {
            const part = changed orelse continue;
            if (panel.host) |host| host.updateMenu(host.context, menu.image, part);
        }
    }

    fn scrollMenu(panel: *Panel) void {
        const menu = if (panel.menu) |*open| open else return;
        menu.scrolls = false;
        const mouse = menu.mouse orelse return;
        if (menu.highlighted == null) return;
        const host = panel.host orelse return;
        const scroll = host.scrollMenu orelse return;
        const distance = scroll(host.context, menu.place, mouse[1]);
        if (distance == 0) return;
        menu.scrolls = true;
        menu.place.y += distance;
        panel.moveMenu(.{ .x = mouse[0], .y = mouse[1] });
    }

    fn closeMenu(panel: *Panel) void {
        const menu = panel.menu orelse return;
        panel.menu = null;
        if (panel.host) |host| host.closeMenu(host.context);
        menu.close();
    }

    fn offerSelection(panel: *Panel) void {
        if (panel.selectedText().len == 0) return;
        if (panel.host) |host| host.ownSelection(host.context);
    }

    fn push(panel: *Panel, widget: *Widget, pushed: bool) void {
        _ = panel;
        const button = &widget.kind.button;
        if (button.pushed == pushed) return;
        button.pushed = pushed;
        // It shows at once what a click does
        switch (button.kind) {
            .command => {},
            .@"switch" => button.selected = !button.selected,
            .radio => if (pushed) {
                button.was_selected = button.selected;
                button.selected = true;
            } else {
                button.selected = button.was_selected;
            },
        }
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

    try panel.handle(.{ .press = .{ .x = 20, .y = 20 } });
    try testing.expectEqual(command.place, panel.takeDamage().?);
    try testing.expectEqual(0, clicks.count);
    try panel.handle(.{ .release = .{ .x = 20, .y = 20 } });
    try testing.expectEqual(1, clicks.count);

    // Not when the mouse leaves it
    try panel.handle(.{ .press = .{ .x = 20, .y = 60 } });
    try testing.expect(box.isSelected());
    try panel.handle(.{ .motion = .{ .x = 150, .y = 60 } });
    try testing.expect(!box.isSelected());
    try panel.handle(.{ .release = .{ .x = 150, .y = 60 } });
    try testing.expectEqual(1, clicks.count);
    try testing.expect(!box.isSelected());

    // But when it comes back
    try panel.handle(.{ .press = .{ .x = 20, .y = 60 } });
    try panel.handle(.{ .motion = .{ .x = 150, .y = 60 } });
    try panel.handle(.{ .motion = .{ .x = 20, .y = 60 } });
    try panel.handle(.{ .release = .{ .x = 20, .y = 60 } });
    try testing.expectEqual(2, clicks.count);
    try testing.expect(box.isSelected());

    command.setEnabled(false);
    panel.on_enter = command;
    try panel.handle(.{ .press = .{ .x = 20, .y = 20 } });
    try panel.handle(.{ .release = .{ .x = 20, .y = 20 } });
    try panel.handle(.{ .key = .{ .symbol = .enter } });
    try testing.expectEqual(2, clicks.count);
    command.setEnabled(true);
    try panel.handle(.{ .key = .{ .symbol = .enter } });
    try testing.expectEqual(3, clicks.count);
}

test "groups of radio buttons" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    var buttons: [4]*Widget = undefined;
    for (&buttons, 0..) |*button, i| {
        const image = try Image.create(4, 4, .rgb);
        image.fill(colors.black);
        button.* = try panel.addButton(.{ .x = @intCast(20 * i), .y = 0, .w = 20, .h = 20 }, .{
            .kind = .radio,
            .group = i / 2,
            .text = "",
            .font = font,
            .images = .{ .normal = image, .edge = .white },
        }, null);
    }
    buttons[0].select();
    buttons[2].select();
    try testing.expect(buttons[0].isSelected());
    // The edge, and then what is around the image
    try testing.expectEqualSlices(u8, &.{ 255, 255, 255 }, panel.image.pixel(5, 5));
    try testing.expectEqualSlices(u8, &colors.gray.rgb(), panel.image.pixel(25, 5));
    try testing.expectEqualSlices(u8, &.{ 0, 0, 0 }, panel.image.pixel(30, 10));
    try panel.handle(.{ .press = .{ .x = 70, .y = 10 } });
    try panel.handle(.{ .release = .{ .x = 70, .y = 10 } });
    for (buttons, [_]bool{ true, false, false, true }) |button, selected| try testing.expectEqual(selected, button.isSelected());
}

test "buttons that stay pushed" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    const image = try Image.create(4, 4, .rgb);
    image.fill(colors.white);
    const button = try panel.addButton(.{ .x = 0, .y = 0, .w = 20, .h = 20 }, .{
        .kind = .@"switch",
        .text = "",
        .font = font,
        .images = .{ .normal = image, .edge = .sunken },
    }, null);
    try testing.expectEqualSlices(u8, &.{ 255, 255, 255 }, panel.image.pixel(8, 8));
    try panel.handle(.{ .press = .{ .x = 5, .y = 5 } });
    try panel.handle(.{ .release = .{ .x = 5, .y = 5 } });
    try testing.expect(button.isSelected());
    // The picture moves with it
    try testing.expectEqualSlices(u8, &colors.gray.rgb(), panel.image.pixel(8, 8));
    try testing.expectEqualSlices(u8, &.{ 255, 255, 255 }, panel.image.pixel(12, 12));
}

test "sliders" {
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    var clicks: Clicks = .{};
    const slider = try panel.addSlider(.{ .x = 0, .y = 0, .w = 122, .h = 15 }, .{ .min = 0, .max = 50, .value = 0 }, .init(&clicks, Clicks.note));
    slider.setValue(99);
    try testing.expectEqual(50, slider.value());
    try testing.expectEqual(0, clicks.count);
    try panel.handle(.{ .press = .{ .x = 110, .y = 5 } });
    try testing.expectEqual(0, clicks.count);
    try panel.handle(.{ .motion = .{ .x = 60, .y = 90 } });
    try panel.handle(.{ .release = .{ .x = 60, .y = 90 } });
    try testing.expectEqual(25, slider.value());
    try panel.handle(.{ .motion = .{ .x = 10, .y = 5 } });
    try testing.expectEqual(1, clicks.count);
    try panel.handle(.{ .wheel = .{ .x = 10, .y = 5, .up = true } });
    try testing.expectEqual(24, slider.value());
    try panel.handle(.{ .middle = .{ .x = 110, .y = 5 } });
    try panel.handle(.{ .release = .{ .x = 110, .y = 5 } });
    try testing.expectEqual(50, slider.value());
    try testing.expectEqual(3, clicks.count);

    // Only where it is released
    slider.kind.slider.continuous = false;
    try panel.handle(.{ .press = .{ .x = 10, .y = 5 } });
    try panel.handle(.{ .release = .{ .x = 10, .y = 5 } });
    try testing.expectEqual(49, slider.value());
    try testing.expectEqual(4, clicks.count);
    try panel.handle(.{ .press = .{ .x = 105, .y = 5 } });
    try panel.handle(.{ .motion = .{ .x = 60, .y = 5 } });
    try testing.expectEqual(25, slider.value());
    try testing.expectEqual(4, clicks.count);
    try panel.handle(.{ .release = .{ .x = 60, .y = 5 } });
    try testing.expectEqual(5, clicks.count);
}

test "changes of a field" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    var clicks: Clicks = .{};
    const field = try panel.addField(.{ .x = 0, .y = 0, .w = 100, .h = 20 }, font, "ab", true);
    field.action = .init(&clicks, Clicks.note);
    try field.setText("abc");
    try panel.handle(.{ .key = .{ .symbol = .left } });
    try testing.expectEqual(0, clicks.count);
    try testing.expectEqual(field, panel.focus);
    try panel.handle(.{ .key = .{ .symbol = .backspace } });
    try panel.handle(.{ .paste = "x" });
    try testing.expectEqual(2, clicks.count);
    try testing.expectEqualStrings("axc", field.text());
}

test "keys of a list next to a field" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 200);
    defer panel.deinit();
    const field = try panel.addField(.{ .x = 0, .y = 0, .w = 100, .h = 20 }, font, "ab", true);
    const list = try panel.addList(.{ .x = 0, .y = 30, .w = 100, .h = 100 }, .init(font), null);
    for (0..5) |_| try list.kind.list.append("row");
    try panel.handle(.{ .motion = .{ .x = 50, .y = 50 } });
    try panel.handle(.{ .key = .{ .symbol = .down } });
    try testing.expectEqual(field, panel.focus);
    try testing.expectEqual(null, list.kind.list.selected);
    panel.lists_take_keys = true;
    try panel.handle(.{ .motion = .{ .x = 50, .y = 51 } });
    try panel.handle(.{ .key = .{ .symbol = .down } });
    try testing.expectEqual(0, list.kind.list.selected);
}

test "pop-up buttons" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    var clicks: Clicks = .{};
    var items = [_]PopUp.Item{ .{ .text = "one" }, .{ .text = "two", .enabled = false }, .{ .text = "three" } };
    const place: Rect = .{ .x = 10, .y = 40, .w = 100, .h = 20 };
    _ = try panel.addFrame(.{ .x = 0, .y = 20, .w = 200, .h = 50 }, "Number", font);
    const popup = try panel.addPopUp(place, .{ .font = font, .items = &items }, .init(&clicks, Clicks.note));
    panel.on_arrows = popup;

    // Those that cannot be chosen are left out
    try panel.handle(.{ .key = .{ .symbol = .down } });
    try testing.expectEqual(2, popup.choice());
    try panel.handle(.{ .key = .{ .symbol = .down } });
    try testing.expectEqual(1, clicks.count);
    try panel.handle(.{ .wheel = .{ .x = 20, .y = 50, .up = true } });
    try testing.expectEqual(0, popup.choice());

    // The list starts at the button
    try panel.handle(.{ .press = .{ .x = 20, .y = 50 } });
    try testing.expectEqual(40, panel.menu.?.place.y);
    try panel.handle(.{ .motion = .{ .x = 20, .y = 70 } });
    try testing.expectEqual(1, panel.menu.?.highlighted);
    try panel.handle(.{ .release = .{ .x = 20, .y = 70 } });
    try testing.expectEqual(0, popup.choice());
    try testing.expectEqual(null, panel.menu);
    try panel.handle(.{ .press = .{ .x = 20, .y = 50 } });
    try panel.handle(.{ .motion = .{ .x = 20, .y = 90 } });
    try panel.handle(.{ .release = .{ .x = 20, .y = 90 } });
    try testing.expectEqual(2, popup.choice());
    try testing.expectEqual(3, clicks.count);
    try panel.handle(.{ .press = .{ .x = 20, .y = 50 } });
    try testing.expectEqual(0, panel.menu.?.place.y);
    try panel.handle(.{ .motion = .{ .x = 150, .y = 50 } });
    try panel.handle(.{ .release = .{ .x = 150, .y = 50 } });
    try testing.expectEqual(3, clicks.count);
}

test "a menu below its button" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    var clicks: Clicks = .{};
    var items = [_]PopUp.Item{ .{ .text = "one" }, .{ .text = "two", .enabled = false } };
    const menu = try panel.addPopUp(.{ .x = 10, .y = 10, .w = 100, .h = 20 }, .{ .font = font, .items = &items, .title = "Menu" }, .init(&clicks, Clicks.note));
    panel.on_arrows = menu;
    try panel.handle(.{ .wheel = .{ .x = 20, .y = 20, .up = false } });
    try panel.handle(.{ .key = .{ .symbol = .down } });
    // Nothing is chosen where the button is
    try panel.handle(.{ .press = .{ .x = 20, .y = 20 } });
    try testing.expectEqual(30, panel.menu.?.place.y);
    try testing.expectEqual(null, panel.menu.?.highlighted);
    try panel.handle(.{ .release = .{ .x = 20, .y = 20 } });
    try testing.expectEqual(0, clicks.count);
    for ([_]usize{ 1, 1, 2 }, [_]i32{ 40, 60, 60 }, 0..) |expected, y, step| {
        if (step == 2) menu.enableItem(1, true);
        try panel.handle(.{ .press = .{ .x = 20, .y = 20 } });
        try panel.handle(.{ .motion = .{ .x = 20, .y = y } });
        try panel.handle(.{ .release = .{ .x = 20, .y = y } });
        try testing.expectEqual(expected, clicks.count);
    }
    try testing.expectEqual(1, menu.choice());
}

test "changes of the items of a pop-up button" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    var items = [_]PopUp.Item{ .{ .text = "b" }, .{ .text = "c" } };
    const popup = try panel.addPopUp(.{ .x = 0, .y = 0, .w = 100, .h = 20 }, .{ .font = font, .items = &items }, null);
    popup.choose(1);
    // What is chosen stays the same
    try popup.insertItem(0, .{ .text = "a" });
    try popup.insertItem(3, .{ .text = "d" });
    try testing.expectEqual(2, popup.choice());
    popup.removeItem(1);
    try testing.expectEqual(1, popup.choice());
    for ([_][]const u8{ "a", "c", "d" }, popup.kind.popup.items) |expected, item| try testing.expectEqualStrings(expected, item.text);
    popup.removeItem(2);
    try testing.expectEqual(1, popup.choice());
}

const Trace = struct {
    text: [8]u8 = undefined,
    len: usize = 0,
    last: Event.Point = undefined,

    fn handler(comptime letter: u8) Drawing.Handler {
        return struct {
            fn call(context: *anyopaque, _: *Widget, point: Event.Point) void {
                const trace: *Trace = @ptrCast(@alignCast(context));
                trace.text[trace.len] = letter;
                trace.len += 1;
                trace.last = point;
            }
        }.call;
    }

    fn paint(_: *anyopaque, _: Canvas, _: Rect) void {}
};

test "a drawing that the mouse holds" {
    var panel: Panel = undefined;
    try panel.init(100, 100);
    defer panel.deinit();
    var trace: Trace = .{};
    _ = try panel.addDrawing(.{ .x = 10, .y = 10, .w = 20, .h = 20 }, .{
        .context = @ptrCast(&trace),
        .paint = Trace.paint,
        .press = Trace.handler('p'),
        .drag = Trace.handler('d'),
        .release = Trace.handler('r'),
    });
    try panel.handle(.{ .press = .{ .x = 50, .y = 50 } });
    try panel.handle(.{ .motion = .{ .x = 15, .y = 15 } });
    try panel.handle(.{ .release = .{ .x = 15, .y = 15 } });
    try testing.expectEqual(0, trace.len);
    try panel.handle(.{ .press = .{ .x = 15, .y = 15 } });
    try panel.handle(.{ .motion = .{ .x = 90, .y = -5 } });
    try testing.expectEqual(-5, trace.last.y);
    try panel.handle(.{ .release = .{ .x = 95, .y = -5 } });
    try panel.handle(.{ .motion = .{ .x = 15, .y = 15 } });
    try testing.expectEqualStrings("pdr", trace.text[0..trace.len]);
    try testing.expectEqual(95, trace.last.x);
}

test "a list that does not fit on the screen" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    var board: Pasteboard = .{ .hidden = 25 };
    panel.host = .{
        .context = &board,
        .ownSelection = Pasteboard.own,
        .requestSelection = Pasteboard.request,
        .openMenu = Pasteboard.openMenu,
        .updateMenu = Pasteboard.updateMenu,
        .closeMenu = Pasteboard.closeMenu,
        .scrollMenu = Pasteboard.scrollMenu,
    };
    var items: [6]PopUp.Item = @splat(.{ .text = "item" });
    const popup = try panel.addPopUp(.{ .x = 0, .y = 0, .w = 100, .h = 20 }, .{ .font = font, .items = &items }, null);
    try panel.handle(.{ .press = .{ .x = 20, .y = 10 } });
    try testing.expectEqual(null, panel.delay());
    try panel.handle(.{ .motion = .{ .x = 20, .y = 92 } });
    // The first step comes at once
    try testing.expectEqual(-10, panel.menu.?.place.y);
    try testing.expectEqual(5, panel.menu.?.highlighted);
    var steps: usize = 0;
    while (panel.delay() != null) : (steps += 1) try panel.handle(.tick);
    try testing.expectEqual(3, steps);
    try testing.expectEqual(-25, panel.menu.?.place.y);
    try panel.handle(.{ .release = .{ .x = 20, .y = 92 } });
    try testing.expectEqual(5, popup.choice());
}

const Pasteboard = struct {
    owned: usize = 0,
    /// How much of a list is below the screen.
    hidden: i32 = 0,
    requested: usize = 0,

    fn openMenu(_: *anyopaque, _: *Image, place: Rect) Rect {
        return place;
    }

    fn updateMenu(_: *anyopaque, _: *Image, _: Rect) void {}

    fn closeMenu(_: *anyopaque) void {}

    fn scrollMenu(context: *anyopaque, _: Rect, y: i32) i32 {
        const board: *Pasteboard = @ptrCast(@alignCast(context));
        const step: i32 = if (y > 90) @min(10, board.hidden) else 0;
        board.hidden -= step;
        return -step;
    }

    fn own(context: *anyopaque) void {
        const board: *Pasteboard = @ptrCast(@alignCast(context));
        board.owned += 1;
    }

    fn request(context: *anyopaque) void {
        const board: *Pasteboard = @ptrCast(@alignCast(context));
        board.requested += 1;
    }

    fn noTab(_: *anyopaque, _: *Widget, key: Key) bool {
        return key.symbol == .tab;
    }
};

test "fields" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    var board: Pasteboard = .{};
    panel.host = .{
        .context = &board,
        .ownSelection = Pasteboard.own,
        .requestSelection = Pasteboard.request,
        .openMenu = Pasteboard.openMenu,
        .updateMenu = Pasteboard.updateMenu,
        .closeMenu = Pasteboard.closeMenu,
    };
    const fixed = try panel.addField(.{ .x = 10, .y = 10, .w = 80, .h = 20 }, font, "fixed", false);
    const first = try panel.addField(.{ .x = 10, .y = 40, .w = 80, .h = 20 }, font, "first", true);
    const second = try panel.addField(.{ .x = 10, .y = 70, .w = 80, .h = 20 }, font, "", true);
    try testing.expectEqual(first, panel.focus);
    try testing.expect(!first.kind.field.focused);
    try panel.handle(.{ .focus = true });
    try testing.expect(first.kind.field.focused);

    try panel.handle(.{ .press = .{ .x = 20, .y = 80 } });
    try panel.handle(.{ .release = .{ .x = 20, .y = 80 } });
    try testing.expect(second.kind.field.focused and !first.kind.field.focused);
    try panel.handle(.{ .key = .{ .text = "x" } });
    try testing.expectEqualStrings("x", second.text());
    try panel.handle(.{ .press = .{ .x = 20, .y = 20 } });
    try testing.expectEqual(second, panel.focus);
    try testing.expectEqualStrings("fixed", fixed.text());

    try testing.expectEqual(0, board.owned);
    try panel.handle(.{ .press = .{ .x = 20, .y = 80, .clicks = 2 } });
    try panel.handle(.{ .release = .{ .x = 20, .y = 80 } });
    try testing.expectEqual(1, board.owned);
    try testing.expectEqualStrings("x", panel.selectedText());
    try panel.handle(.selection_lost);
    try testing.expectEqualStrings("", panel.selectedText());
    try panel.handle(.{ .middle = .{ .x = 20, .y = 80 } });
    try testing.expectEqual(1, board.requested);
    try panel.handle(.{ .paste = "yz" });
    try testing.expectEqual(3, second.text().len);

    try panel.handle(.{ .key = .{ .symbol = .tab, .text = "\t" } });
    try testing.expectEqual(first, panel.focus);
    try panel.handle(.{ .key = .{ .symbol = .tab, .shift = true } });
    try testing.expectEqual(second, panel.focus);

    // It is finished by some keys, by going to another one or to another window
    var clicks: Clicks = .{};
    second.on_finished = .init(&clicks, Clicks.note);
    try panel.handle(.{ .key = .{ .symbol = .enter, .text = "\r" } });
    try panel.handle(.{ .key = .{ .symbol = .escape } });
    try testing.expectEqual(2, clicks.count);
    try panel.handle(.{ .press = .{ .x = 20, .y = 80 } });
    try panel.handle(.{ .release = .{ .x = 20, .y = 80 } });
    try testing.expectEqual(2, clicks.count);
    try panel.handle(.{ .focus = false });
    try panel.handle(.{ .focus = true });
    try testing.expectEqual(3, clicks.count);
    try panel.handle(.{ .key = .{ .symbol = .tab } });
    try testing.expectEqual(4, clicks.count);
    panel.setFocus(second);
    panel.removeFocus();
    try testing.expect(!second.kind.field.focused);
    try testing.expectEqual(4, clicks.count);
    panel.setFocus(second);

    second.key_filter = .{ .context = &board, .call = Pasteboard.noTab };
    try panel.handle(.{ .key = .{ .symbol = .tab, .text = "\t" } });
    try testing.expectEqual(3, second.text().len);
}

test "pages and radio buttons" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    const place: Rect = .{ .x = 10, .y = 10, .w = 80, .h = 20 };
    const lower: Rect = .{ .x = 10, .y = 40, .w = 80, .h = 20 };
    panel.adding_to = onPage(0);
    const a = try panel.addButton(place, .{ .kind = .radio, .text = "a", .font = font, .selected = true }, null);
    const b = try panel.addButton(lower, .{ .kind = .radio, .text = "b", .font = font }, null);
    panel.adding_to = onPage(1);
    const frame = try panel.addFrame(.{ .x = 0, .y = 0, .w = 150, .h = 90 }, "frame", font);
    frame.hint = "frame";
    const field = try panel.addField(place, font, "", true);
    try panel.handle(.{ .focus = true });

    // Not when the mouse goes away while it holds the button
    try panel.handle(.{ .press = .{ .x = 20, .y = 50 } });
    try testing.expect(b.isSelected());
    try panel.handle(.{ .motion = .{ .x = 190, .y = 90 } });
    try panel.handle(.{ .release = .{ .x = 190, .y = 90 } });
    try testing.expect(a.isSelected() and !b.isSelected());
    for (0..2) |_| {
        try panel.handle(.{ .press = .{ .x = 20, .y = 50 } });
        try panel.handle(.{ .release = .{ .x = 20, .y = 50 } });
        try testing.expect(!a.isSelected() and b.isSelected());
    }

    try testing.expectEqual(null, panel.focus);
    try testing.expectEqual(null, panel.hintAt(.{ .x = 120, .y = 50 }));
    panel.showPage(1);
    try testing.expect(field.kind.field.focused);
    try testing.expectEqual(frame, panel.hintAt(.{ .x = 120, .y = 50 }));
    try testing.expectEqual(null, panel.hintAt(.{ .x = 20, .y = 20 }));
    panel.showPage(0);
    try testing.expectEqual(null, panel.focus);
    try testing.expect(!field.kind.field.focused);
}

test "a widget on several pages" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(100, 100);
    defer panel.deinit();
    panel.adding_to = onPages(&.{ 0, 2 });
    const label = try panel.addLabel(.{ .x = 10, .y = 10, .w = 20, .h = 20 }, .{ .font = font, .background = colors.white });
    for ([_]bool{ true, false, true, false }, 0..) |visible, page| {
        panel.showPage(page);
        try testing.expectEqual(visible, label.isVisible());
        try testing.expectEqual((if (visible) colors.white else colors.gray).red, panel.image.pixel(15, 15)[0]);
    }
}

test "double clicks and buttons with an image" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    var clicks: Clicks = .{};
    const list = try panel.addList(.{ .x = 0, .y = 0, .w = 90, .h = 90 }, .init(font), null);
    list.on_double = .init(&clicks, Clicks.note);
    for ([_][]const u8{ "a", "b" }) |text| try list.kind.list.append(text);
    const row = list.kind.list.row_h;
    // Not if they are for different rows, or in the scroller
    for ([_]struct { i32, i32, u32, usize }{ .{ 50, 5, 1, 0 }, .{ 50, 5 + row, 2, 0 }, .{ 50, 5 + row, 1, 0 }, .{ 50, 5 + row, 2, 1 }, .{ 5, 5, 2, 1 } }) |step| {
        try panel.handle(.{ .press = .{ .x = step[0], .y = step[1], .clicks = step[2] } });
        try panel.handle(.{ .release = .{ .x = step[0], .y = step[1] } });
        try testing.expectEqual(step[3], clicks.count);
    }

    var images: Button.Images = .{ .normal = try Image.create(10, 10, .rgb), .selected = try Image.create(10, 10, .rgb) };
    images.normal.?.fill(colors.black);
    images.selected.?.fill(colors.dark_gray);
    const button = try panel.addButton(.{ .x = 100, .y = 0, .w = 30, .h = 40 }, .{ .text = "x", .font = font, .images = images }, null);
    try testing.expectEqual(0, panel.image.pixel(113, 5)[0]);
    try testing.expectEqual(0, panel.image.pixel(114, 5)[0]);
    try panel.handle(.{ .press = .{ .x = 110, .y = 10 } });
    try testing.expectEqual(colors.dark_gray.red, panel.image.pixel(113, 5)[0]);
    try testing.expectEqual(255, panel.image.pixel(103, 20)[0]);
    try panel.handle(.{ .release = .{ .x = 110, .y = 10 } });
    button.setEnabled(false);
    try testing.expectEqual(0, panel.image.pixel(113, 5)[0] ^ panel.image.pixel(114, 5)[0] ^ colors.gray.red);
}

test "tabs" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(300, 100);
    defer panel.deinit();
    const place: Rect = .{ .x = 0, .y = 0, .w = 300, .h = 100 };
    const tabs = try panel.addTabs(place, font, &.{ "First", "Second" });
    const box = tabs.kind.tabs.inside(place);
    var clicks: Clicks = .{};
    for (0..2) |page| {
        panel.adding_to = onPage(page);
        const button = try panel.addButton(.{ .x = box.x + 10, .y = box.y + 10, .w = 50, .h = 20 }, .{ .text = "", .font = font }, .init(&clicks, Clicks.note));
        button.enabled = page == 1;
    }
    const point: Event.Point = .{ .x = box.x + 20, .y = box.y + 20 };
    for ([_]usize{ 0, 1, 1 }, 0..) |expected, step| {
        try panel.handle(.{ .press = point });
        try panel.handle(.{ .release = point });
        try testing.expectEqual(expected, clicks.count);
        const x: i32 = if (step == 0) 8 + font.width("First") + 40 else 30;
        try panel.handle(.{ .press = .{ .x = x, .y = 8 } });
        try testing.expectEqual(null, panel.held);
        try panel.handle(.{ .release = .{ .x = x, .y = 8 } });
        try testing.expectEqual(@as(usize, if (step == 0) 1 else 0), panel.page);
    }
}

test "another size and title" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(100, 50);
    defer panel.deinit();
    const frame = try panel.addFrame(.{ .x = 10, .y = 5, .w = 80, .h = 40 }, "", font);
    try testing.expectEqual(colors.gray.rgb(), panel.image.pixel(12, 20)[0..3].*);
    const corner = panel.image.pixel(10, 5)[0..3].*;
    try testing.expect(!std.mem.eql(u8, &corner, &colors.gray.rgb()));
    _ = panel.takeDamage();
    // Its upper edge is in the middle of the title
    frame.setTitle("Title");
    try testing.expectEqual(Rect{ .x = 10, .y = 5, .w = 80, .h = font.height }, panel.takeDamage().?);
    try testing.expectEqual(colors.gray.rgb(), panel.image.pixel(10, 5)[0..3].*);
    frame.setTitle("");
    try testing.expectEqual(corner, panel.image.pixel(10, 5)[0..3].*);

    try panel.resize(200, 60);
    try testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 200, .h = 60 }, panel.takeDamage().?);
    try testing.expectEqual(200, panel.image.width);
    try testing.expectEqual(corner, panel.image.pixel(10, 5)[0..3].*);
    try testing.expectEqual(colors.gray.rgb(), panel.image.pixel(199, 59)[0..3].*);

    const field = try panel.addField(.{ .x = 100, .y = 10, .w = 80, .h = 20 }, font, "some text", true);
    field.selectAll();
    try testing.expectEqualStrings("some text", panel.selectedText());
}

test "widgets in an area" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var panel: Panel = undefined;
    try panel.init(200, 100);
    defer panel.deinit();
    const place: Rect = .{ .x = 0, .y = 0, .w = 200, .h = 53 };
    const area = try panel.addArea(place, .{ .length = 200 });
    panel.adding_in = area;
    var clicks: Clicks = .{};
    var fields: [2]*Widget = undefined;
    for (&fields, 0..) |*field, i| {
        const y: i32 = @intCast(2 + 150 * i);
        // Wider than the area
        _ = try panel.addButton(.{ .x = 22, .y = y, .w = 300, .h = 20 }, .{ .kind = .@"switch", .text = "", .font = font }, .init(&clicks, Clicks.note));
        field.* = try panel.addField(.{ .x = 22, .y = y + 25, .w = 60, .h = 20 }, font, "", true);
    }
    panel.adding_in = null;
    const below = try panel.addButton(.{ .x = 0, .y = 60, .w = 200, .h = 40 }, .{ .text = "", .font = font }, null);
    try panel.handle(.{ .focus = true });

    // What is outside cannot be clicked, and nothing is drawn there
    const pixel = panel.image.pixel(100, 58)[0..3].*;
    try panel.handle(.{ .press = .{ .x = 30, .y = 57 } });
    try panel.handle(.{ .release = .{ .x = 30, .y = 57 } });
    try panel.handle(.{ .wheel = .{ .x = 30, .y = 10, .up = false } });
    try testing.expectEqual(2 - 16, panel.widgets.items[1].place.y);
    try testing.expectEqual(-16 + 27, fields[0].place.y);
    try testing.expectEqualSlices(u8, &pixel, panel.image.pixel(100, 58)[0..3]);
    try testing.expectEqual(below, panel.at(.{ .x = 30, .y = 70 }));
    try testing.expectEqual(0, clicks.count);
    try panel.handle(.{ .wheel = .{ .x = 30, .y = 10, .up = false, .step = .page } });
    try panel.handle(.{ .wheel = .{ .x = 30, .y = 10, .up = false, .step = .page } });
    try panel.handle(.{ .wheel = .{ .x = 30, .y = 10, .up = false, .step = .page } });
    try testing.expectEqual(150, area.kind.area.offset);
    try panel.handle(.{ .press = .{ .x = 150, .y = 10 } });
    try panel.handle(.{ .release = .{ .x = 150, .y = 10 } });
    try testing.expectEqual(1, clicks.count);

    // The keys make their field visible
    try testing.expectEqual(fields[0], panel.focus);
    try panel.handle(.{ .key = .{ .symbol = .tab } });
    try testing.expectEqual(150, area.kind.area.offset);
    try panel.handle(.{ .key = .{ .symbol = .tab } });
    try testing.expectEqual(25, area.kind.area.offset);
    try testing.expectEqual(2, fields[0].place.y);
    try panel.handle(.{ .key = .{ .symbol = .tab, .shift = true } });
    try testing.expectEqual(145, area.kind.area.offset);

    // The scroller, also with the second button
    try panel.handle(.{ .press = .{ .x = 10, .y = 45 } });
    try testing.expectEqual(200, panel.delay());
    try panel.handle(.tick);
    try testing.expectEqual(150, area.kind.area.offset);
    try panel.handle(.{ .release = .{ .x = 10, .y = 45 } });
    try testing.expectEqual(null, panel.delay());
    try panel.handle(.{ .middle = .{ .x = 10, .y = 25 } });
    try testing.expect(panel.held_by_middle);
    try panel.handle(.{ .release = .{ .x = 10, .y = 25 } });
    try testing.expectEqual(100, area.kind.area.offset);
}

test {
    _ = area_zig;
    _ = bubble;
    _ = tabs_zig;
    _ = draw;
    _ = field_zig;
    _ = list_zig;
    _ = popup_zig;
    _ = slider_zig;
    _ = view_zig;
}
