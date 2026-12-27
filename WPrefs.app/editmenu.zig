//! Menus that the user can edit with the mouse. Those of the applications menu have windows of their own,
//! and others are in the section, with items that can be dragged into them.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const menuitem = @import("menuitem.zig");
const render = @import("render");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const Canvas = render.Canvas;
const Host = host_zig.Host;
const Rect = render.Rect;
const colors = ui.colors;

const Error = error{OutOfMemory};

/// What the section wants to know. The context is that of all menus.
pub const Listener = struct {
    context: *anyopaque,
    /// Null when nothing is selected any more.
    selected: *const fn (context: *anyopaque, item: ?*Item) void,
    /// It has another label.
    renamed: *const fn (context: *anyopaque, item: *Item) void,
    destroyed: *const fn (context: *anyopaque, item: *Item) void,
    /// The user has dragged one out of its menu.
    mayRemove: *const fn (context: *anyopaque, item: *Item) bool,
};

pub const Item = struct {
    menu: *Menu,
    label: [:0]const u8,
    /// Null for a submenu and for the title.
    data: ?menuitem.Data = null,
    submenu: ?*Menu = null,
    /// It is in the window that follows the mouse.
    is_away: bool = false,

    fn destroy(item: *Item) void {
        const listener = item.menu.shared.listener;
        listener.destroyed(listener.context, item);
        gpa.free(item.label);
        if (item.data) |data| data.deinit();
        if (item.submenu) |submenu| submenu.destroy();
        gpa.destroy(item);
    }

    fn setSubmenu(item: *Item, submenu: *Menu) void {
        item.submenu = submenu;
        submenu.parent = item.menu;
    }

    fn setLabel(item: *Item, label: []const u8) Error!void {
        const new = try gpa.dupeSentinel(u8, label, 0);
        gpa.free(item.label);
        item.label = new;
    }

    fn paint(item: *const Item, canvas: Canvas, r: Rect) void {
        const menu = item.menu;
        const is_title = item == menu.title();
        const is_selected = item == menu.selected;
        canvas.fill(r, if (is_title) colors.black else if (is_selected) colors.white else colors.gray);
        const inside = canvas.clipped(r);
        // The line at the right belongs to the menu
        ui.drawRelief(inside, .{ .x = r.x, .y = r.y, .w = r.w + 1, .h = r.h }, .raised);
        const font = if (is_title) menu.shared.bold else menu.shared.font;
        inside.text(font, r.x + 5, r.y + 3, item.label, if (is_title) colors.white else colors.black);
        const right = r.x + r.w;
        if (item.submenu != null) {
            const middle = r.y + @divTrunc(r.h, 2) - 1;
            const bottom = r.y + r.h - 8;
            inside.line(right - 11, r.y + 6, right - 6, middle, colors.dark_gray);
            inside.line(right - 11, bottom, right - 6, middle, colors.white);
            inside.line(right - 12, r.y + 6, right - 12, bottom, colors.black);
        } else if (item.data != null and item.data.?.opensMenu()) {
            const x = right - 12;
            const y = r.y + @divTrunc(r.h - 7, 2);
            inside.line(x, y + 3, x + 6, y + 3, colors.black);
            inside.line(x + 3, y, x + 3, y + 6, colors.black);
        }
    }
};

/// What all menus have in common.
pub const Shared = struct {
    /// Of the section.
    host: *Host,
    font: *render.Font,
    bold: *render.Font,
    listener: Listener,
    all: std.ArrayList(*Menu) = .empty,

    pub fn init(host: *Host, listener: Listener) Shared {
        return .{ .host = host, .font = host.font, .bold = host.boldFontOfSize(0), .listener = listener };
    }

    fn itemHeight(shared: *const Shared) i32 {
        return shared.font.height + 6;
    }

    fn titleHeight(shared: *const Shared) i32 {
        return shared.bold.height + 8;
    }
};

/// A window of a menu. For WINGs it is a widget.
const Window = struct {
    widget: c.W_WidgetType,
    view: *c.WMView,
    host: Host,
    field: *ui.Widget,
    close: *ui.Widget,

    fn id(own: *const Window) c.Window {
        return c.WMViewXID(own.view);
    }
};

const edge = 1;

pub const Menu = struct {
    shared: *Shared,
    /// The first one is the title, if there is one.
    items: std.ArrayList(*Item) = .empty,
    kind: union(enum) {
        /// In the section, with this width. New items come from it, and it always stays the same.
        source: i32,
        /// Null until it has been visible.
        window: ?*Window,
    },
    /// What shows it.
    drawing: ?*ui.Widget = null,
    /// The one above, if it is a submenu.
    parent: ?*Menu = null,
    selected: ?*Item = null,
    is_editing: bool = false,
    /// It stays when another item is selected in the menu above.
    is_torn_off: bool = false,
    has_close_button: bool = false,
    is_mapped: bool = false,
    /// Before the section was hidden.
    was_mapped: bool = false,
    last_pressed: ?*Item = null,

    /// With a window of its own.
    pub fn create(shared: *Shared, label: []const u8) Error!*Menu {
        const menu = try gpa.create(Menu);
        menu.* = .{ .shared = shared, .kind = .{ .window = null } };
        try shared.all.append(gpa, menu);
        _ = try menu.add(label, null);
        return menu;
    }

    pub fn createSource(shared: *Shared, w: i32) Error!*Menu {
        const menu = try gpa.create(Menu);
        menu.* = .{ .shared = shared, .kind = .{ .source = w } };
        return menu;
    }

    /// After all items are there.
    pub fn show(menu: *Menu, x: i32, y: i32) Error!void {
        const size = menu.measure();
        menu.drawing = try menu.shared.host.panel.addDrawing(.{ .x = x, .y = y, .w = size[0], .h = size[1] }, menu.asDrawing());
    }

    fn asDrawing(menu: *Menu) ui.Drawing {
        return .{ .context = menu, .paint = paint, .press = press };
    }

    fn destroy(menu: *Menu) void {
        for (menu.items.items) |item| item.destroy();
        menu.items.deinit(gpa);
        if (std.mem.findScalar(*Menu, menu.shared.all.items, menu)) |i| _ = menu.shared.all.orderedRemove(i);
        if (menu.window()) |own| {
            own.host.deinit();
            c.W_DestroyView(own.view);
            gpa.destroy(own);
        }
        gpa.destroy(menu);
    }

    fn window(menu: *const Menu) ?*Window {
        return switch (menu.kind) {
            .source => null,
            .window => |own| own,
        };
    }

    fn isSource(menu: *const Menu) bool {
        return menu.kind == .source;
    }

    pub fn title(menu: *const Menu) ?*Item {
        return if (menu.isSource()) null else menu.items.items[0];
    }

    /// Without the title.
    pub fn contents(menu: *const Menu) []const *Item {
        return menu.items.items[@intFromBool(!menu.isSource())..];
    }

    /// At the end. The data belongs to the item.
    pub fn add(menu: *Menu, label: []const u8, data: ?menuitem.Data) Error!*Item {
        const item = try gpa.create(Item);
        item.* = .{ .menu = menu, .label = try gpa.dupeSentinel(u8, label, 0), .data = data };
        try menu.items.append(gpa, item);
        return item;
    }

    pub fn addSubmenu(menu: *Menu, label: []const u8, submenu: *Menu) Error!void {
        const item = try menu.add(label, null);
        item.setSubmenu(submenu);
    }

    fn clone(menu: *const Menu) Error!*Menu {
        const copy: *Menu = try .create(menu.shared, menu.title().?.label);
        for (menu.contents()) |item| {
            const data = if (item.data) |data| try data.clone() else null;
            const new = try copy.add(item.label, data);
            if (item.submenu) |submenu| new.setSubmenu(try submenu.clone());
        }
        return copy;
    }

    // The size

    pub fn measure(menu: *const Menu) [2]i32 {
        const shared = menu.shared;
        var w: i32 = 0;
        for (menu.items.items) |item| w = @max(w, (if (item == menu.title()) shared.bold else shared.font).width(item.label));
        w += shared.itemHeight() + 10;
        if (menu.isSource()) w = menu.kind.source;
        return .{ w, menu.offsetOf(menu.items.items.len) };
    }

    /// Where the item with this number begins.
    fn offsetOf(menu: *const Menu, index: usize) i32 {
        const n: i32 = @intCast(index);
        if (menu.isSource() or n == 0) return n * menu.shared.itemHeight() + edge;
        return menu.shared.titleHeight() + (n - 1) * menu.shared.itemHeight() + edge;
    }

    fn placeOf(menu: *const Menu, index: usize) Rect {
        return menu.placeAt(menu.drawing.?.place, index);
    }

    /// After an item has been changed, added or removed.
    fn update(menu: *Menu) void {
        const own = menu.window() orelse return;
        const place = &menu.drawing.?.place;
        const w, const h = menu.measure();
        if (place.w != w or place.h != h) {
            place.w = w;
            place.h = h;
            own.close.place.x = w - 20 + edge;
            c.W_ResizeView(own.view, @intCast(w), @intCast(h));
            own.host.resize(w, h) catch common.oom();
        }
        menu.repaint();
    }

    fn repaint(menu: *Menu) void {
        const drawing = menu.drawing orelse return;
        drawing.paint();
        const own = menu.window() orelse return menu.shared.host.update();
        // They are on it
        own.field.paint();
        own.close.paint();
        own.host.update();
    }

    fn paint(context: *anyopaque, canvas: Canvas, place: Rect) void {
        const menu: *Menu = @ptrCast(@alignCast(context));
        canvas.fill(place, colors.dark_gray);
        ui.drawRelief(canvas, place, .simple);
        for (menu.items.items, 0..) |item, i| if (!item.is_away) item.paint(canvas, menu.placeAt(place, i));
    }

    fn placeAt(menu: *const Menu, whole: Rect, index: usize) Rect {
        const h = if (!menu.isSource() and index == 0) menu.shared.titleHeight() else menu.shared.itemHeight();
        return .{ .x = whole.x + edge, .y = whole.y + menu.offsetOf(index), .w = whole.w - 2 * edge, .h = h };
    }

    // The window

    fn realize(menu: *Menu) Error!*Window {
        if (menu.window()) |own| return own;
        const screen = menu.shared.host.screen;
        const w, const h = menu.measure();
        const own = try gpa.create(Window);
        const view: *c.WMView = c.W_CreateTopView(screen) orelse return error.OutOfMemory;
        own.* = .{ .widget = .{ .widgetClass = widgetClass(), .view = view }, .view = view, .host = undefined, .field = undefined, .close = undefined };
        c.W_ResizeView(view, @intCast(w), @intCast(h));
        try own.host.initWindow(&own.widget);
        const panel = &own.host.panel;
        panel.adding_to = ui.onPages(&.{ @backingInt(Page.editing), @backingInt(Page.editing_closeable) });
        own.field = try panel.addField(.{ .x = 0, .y = 0, .w = w, .h = menu.shared.itemHeight() }, menu.shared.font, "", true);
        own.field.kind.field.beveled = false;
        own.field.key_filter = .{ .context = menu, .call = onFieldKey };
        panel.adding_to = ui.onPages(&.{ @backingInt(Page.closeable), @backingInt(Page.editing_closeable) });
        own.close = try panel.addButton(.{ .x = w - 20 + edge, .y = 3 + edge, .w = 15, .h = 15 }, .{ .text = "X", .font = menu.shared.font }, .init(menu, onClose));
        panel.adding_to = null;
        menu.kind = .{ .window = own };
        menu.drawing = try panel.addDrawing(.{ .x = 0, .y = 0, .w = w, .h = h }, menu.asDrawing());

        c.W_RealizeView(view);
        c.WMMapWidget(own.host.box);
        writeAttributes(own.host.display, own.id());
        own.host.finish();
        return own;
    }

    fn map(menu: *Menu) void {
        const own = menu.window() orelse return;
        c.W_MapView(own.view);
        menu.is_mapped = true;
    }

    fn unmap(menu: *Menu) void {
        const own = menu.window() orelse return;
        c.W_UnmapView(own.view);
        menu.is_mapped = false;
    }

    pub fn open(menu: *Menu, x: i32, y: i32) Error!void {
        const own = try menu.realize();
        const hints: *c.XSizeHints = c.XAllocSizeHints() orelse return error.OutOfMemory;
        defer _ = c.XFree(hints);
        hints.flags = c.USPosition;
        hints.x = x;
        hints.y = y;
        c.W_MoveView(own.view, x, y);
        c.XSetWMNormalHints(own.host.display, own.id(), hints);
        menu.map();
    }

    /// With all submenus.
    pub fn hide(menu: *Menu) void {
        menu.was_mapped = menu.is_mapped;
        if (menu.is_mapped) menu.unmap();
        for (menu.contents()) |item| if (item.submenu) |submenu| submenu.hide();
    }

    /// Those that were visible before.
    pub fn unhide(menu: *Menu) void {
        if (menu.was_mapped) menu.map();
        for (menu.contents()) |item| if (item.submenu) |submenu| submenu.unhide();
    }

    fn openSubmenu(menu: *Menu, item: *const Item) Error!void {
        const submenu = item.submenu orelse return;
        if (submenu.is_mapped) return;
        const place = c.WMGetViewScreenPosition(menu.window().?.view);
        const index = std.mem.findScalar(*Item, menu.items.items, @constCast(item)).?;
        const w = menu.drawing.?.place.w;
        // Its first item is beside this one
        try submenu.open(place.x + w, place.y + menu.offsetOf(index) - edge - menu.shared.titleHeight());
        submenu.is_torn_off = false;
    }

    fn tearOff(menu: *Menu) void {
        const above = menu.parent orelse return;
        menu.is_torn_off = true;
        menu.has_close_button = true;
        menu.showWidgets();
        if (above.selected) |item| if (item.submenu == menu) above.deselect();
    }

    fn onClose(menu: *Menu, _: *ui.Widget) void {
        menu.has_close_button = false;
        menu.showWidgets();
        menu.hide();
    }

    const Page = enum(u2) { plain, editing, closeable, editing_closeable };

    /// The field and the button are visible when they are needed.
    fn showWidgets(menu: *Menu) void {
        const own = menu.window() orelse return;
        // The title and the button are at the same place
        const closeable = menu.has_close_button and !(menu.is_editing and menu.selected == menu.title());
        const page: Page = if (menu.is_editing) (if (closeable) .editing_closeable else .editing) else if (closeable) .closeable else .plain;
        own.host.panel.showPage(@backingInt(page));
        menu.repaint();
    }

    // The selection

    fn deselect(menu: *Menu) void {
        const item = menu.selected orelse return;
        menu.selected = null;
        menu.repaint();
        const listener = menu.shared.listener;
        listener.selected(listener.context, null);
        if (item.submenu) |submenu| if (!submenu.is_torn_off) submenu.hide();
    }

    fn select(menu: *Menu, new: ?*Item) void {
        if (menu.isSource() or menu.selected == new) return;
        menu.deselect();
        if (menu.is_editing) menu.stopEditing(false);
        const item = new orelse return;
        menu.selected = item;
        if (item == menu.title()) return;
        menu.repaint();
        menu.openSubmenu(item) catch common.oom();
        for (menu.shared.all.items) |other| if (other != menu) other.leave();
        const listener = menu.shared.listener;
        listener.selected(listener.context, item);
    }

    /// Something is selected in another menu.
    fn leave(menu: *Menu) void {
        const item = menu.selected orelse return;
        const was_editing = menu.is_editing;
        if (item.submenu == null) menu.deselect();
        if (was_editing) menu.stopEditing(false);
    }

    // The labels

    fn edit(menu: *Menu, item: *Item) Error!void {
        const own = menu.window() orelse return;
        const index = std.mem.findScalar(*Item, menu.items.items, item).?;
        const whole = menu.drawing.?.place;
        own.field.place = .{ .x = 0, .y = menu.placeOf(index).y, .w = whole.w, .h = menu.shared.itemHeight() };
        try own.field.setText(item.label);
        own.field.selectAll();
        menu.is_editing = true;
        menu.showWidgets();
        own.host.panel.setFocus(own.field);
        own.host.update();
    }

    fn stopEditing(menu: *Menu, keep: bool) void {
        const own = menu.window().?;
        menu.is_editing = false;
        own.host.panel.removeFocus();
        if (keep) if (menu.selected) |item| {
            item.setLabel(own.field.text()) catch common.oom();
            menu.update();
            if (item.submenu) |submenu| submenu.rename(item.label) catch common.oom();
            const listener = menu.shared.listener;
            listener.renamed(listener.context, item);
        };
        menu.showWidgets();
    }

    fn rename(menu: *Menu, label: []const u8) Error!void {
        try menu.title().?.setLabel(label);
        menu.update();
    }

    fn onFieldKey(context: *anyopaque, _: *ui.Widget, key: ui.Key) bool {
        const menu: *Menu = @ptrCast(@alignCast(context));
        switch (key.symbol) {
            .escape => menu.stopEditing(false),
            .enter => menu.stopEditing(true),
            .tab => {
                const items = menu.items.items;
                const i = std.mem.findScalar(*Item, items, menu.selected.?).?;
                menu.stopEditing(true);
                if (if (key.shift) i == 0 else i + 1 == items.len) return true;
                const next = items[if (key.shift) i - 1 else i + 1];
                menu.select(next);
                menu.edit(next) catch common.oom();
            },
            else => return false,
        }
        return true;
    }

    // The mouse

    fn press(context: *anyopaque, _: *ui.Widget, point: ui.Event.Point) void {
        const menu: *Menu = @ptrCast(@alignCast(context));
        const item = for (menu.items.items, 0..) |item, i| {
            if (menu.placeOf(i).contains(point.x, point.y)) break item;
        } else return;
        const again = menu.last_pressed == item and point.clicks % 2 == 0;
        menu.last_pressed = item;
        menu.select(item);
        if (again) menu.edit(item) catch common.oom();
        menu.track(item) catch common.oom();
    }

    fn hostOf(menu: *const Menu) *Host {
        return if (menu.window()) |own| &own.host else menu.shared.host;
    }

    /// Of its upper left corner, on the screen.
    fn origin(menu: *const Menu) [2]c_int {
        const x, const y = positionOf(menu.hostOf().display, menu.hostOf().window);
        const place = menu.drawing.?.place;
        return .{ x + place.x, y + place.y };
    }

    /// Until the button is released, or something is dragged.
    fn track(menu: *Menu, item: *Item) Error!void {
        const display = menu.shared.host.display;
        const start = pointer(display);
        while (true) {
            var event: c.XEvent = undefined;
            c.WMNextEvent(display, &event);
            switch (event.type) {
                c.ButtonRelease => return,
                c.MotionNotify => {
                    const motion = event.xmotion;
                    if (@abs(motion.x_root - start[0]) <= 5 and @abs(motion.y_root - start[1]) <= 5) continue;
                    if (item == menu.title()) return menu.dragWindow(start);
                    return dragItem(item, motion.state & c.ControlMask != 0, start);
                },
                else => pass(&event),
            }
        }
    }

    fn dragWindow(menu: *Menu, start: [2]c_int) void {
        const own = menu.window().?;
        const display = own.host.display;
        c.W_RaiseView(own.view);
        const x, const y = positionOf(display, own.id());
        grabPointer(display);
        defer _ = c.XUngrabPointer(display, c.CurrentTime);
        menu.tearOff();
        while (true) {
            var event: c.XEvent = undefined;
            c.WMNextEvent(display, &event);
            switch (event.type) {
                c.ButtonRelease => return,
                c.MotionNotify => {
                    while (c.XCheckMaskEvent(display, c.ButtonMotionMask, &event) != 0) {}
                    c.W_MoveView(own.view, event.xmotion.x_root - start[0] + x, event.xmotion.y_root - start[1] + y);
                },
                else => pass(&event),
            }
        }
    }

    fn remove(menu: *Menu, item: *Item) void {
        const i = std.mem.findScalar(*Item, menu.items.items, item) orelse return;
        _ = menu.items.orderedRemove(i);
        if (menu.last_pressed == item) menu.last_pressed = null;
        menu.update();
    }

    /// Where its upper edge is on the screen.
    fn drop(menu: *Menu, item: *Item, y: c_int) Error!void {
        const h = menu.shared.itemHeight();
        const distance = y - menu.origin()[1] - menu.shared.titleHeight();
        const index: usize = @intCast(1 + @max(0, @divTrunc(distance + @divTrunc(h, 2), h)));
        try menu.items.insert(gpa, @min(index, menu.items.items.len), item);
        item.menu = menu;
        item.is_away = false;
        if (item.submenu) |submenu| submenu.parent = menu;
        menu.update();
    }
};

/// Moves or copies an item, or removes it if it is dropped outside.
fn dragItem(item: *Item, wants_copy: bool, start: [2]c_int) Error!void {
    const menu = item.menu;
    const shared = menu.shared;
    const display = shared.host.display;
    menu.select(null);

    const is_copy = menu.isSource() or wants_copy;
    const index = std.mem.findScalar(*Item, menu.items.items, item).?;
    const place = menu.placeOf(index);
    const x, const y = positionOf(display, menu.hostOf().window);
    const from = [2]c_int{ x + place.x, y + place.y };
    const offset = [2]c_int{ start[0] - from[0], start[1] - from[1] };
    var icon: Icon = .create(item, .{ .x = from[0], .y = from[1], .w = place.w, .h = place.h }, is_copy);
    defer icon.destroy();
    if (!is_copy) {
        item.is_away = true;
        menu.repaint();
    }

    grabPointer(display);
    // As it is at first, also if the mouse does not move any more
    var target: Target = .at(item, is_copy, pointer(display));
    icon.follow(target, offset);
    while (true) {
        var event: c.XEvent = undefined;
        c.WMNextEvent(display, &event);
        switch (event.type) {
            c.ButtonRelease => break,
            c.MotionNotify => {
                while (c.XCheckMaskEvent(display, c.ButtonMotionMask, &event) != 0) {}
                target = .at(item, is_copy, pointer(display));
                icon.follow(target, offset);
            },
            else => pass(&event),
        }
    }
    _ = c.XUngrabPointer(display, c.CurrentTime);
    icon.setCursor(false);

    const top = target.point[1] - offset[1];
    if (target.menu) |new_menu| {
        if (!is_copy) {
            menu.remove(item);
            return new_menu.drop(item, top);
        }
        const copy = try gpa.create(Item);
        copy.* = .{ .menu = new_menu, .label = try gpa.dupeSentinel(u8, item.label, 0) };
        if (item.data) |data| copy.data = try data.clone();
        // Before the drop, which can be into the menu that is copied
        if (item.submenu) |submenu| copy.setSubmenu(try submenu.clone());
        return new_menu.drop(copy, top);
    }
    if (is_copy) return icon.slide(from);

    var may_remove = false;
    if (!target.is_inside_item) {
        icon.unmap();
        may_remove = shared.listener.mayRemove(shared.listener.context, item);
        icon.map();
    }
    menu.remove(item);
    if (may_remove) return item.destroy();
    icon.slide(from);
    try menu.drop(item, from[1]);
}

/// What is under the mouse.
const Target = struct {
    point: [2]c_int,
    /// Where the item can be dropped.
    menu: ?*Menu,
    /// An item cannot be moved into its own submenu.
    is_inside_item: bool = false,

    fn at(item: *const Item, is_copy: bool, point: [2]c_int) Target {
        const shared = item.menu.shared;
        const host = shared.host;
        const menu = findMenu(shared, host.display, c.XRootWindow(host.display, host.context.screen_number), point[0], point[1]);
        if (!is_copy) {
            var above = menu;
            while (above) |other| : (above = other.parent) {
                if (item.submenu == other) return .{ .point = point, .menu = null, .is_inside_item = true };
            }
        }
        return .{ .point = point, .menu = menu };
    }

    /// The first menu there, also below the windows of others.
    fn findMenu(shared: *const Shared, display: *c.Display, window: c.Window, x: c_int, y: c_int) ?*Menu {
        for (shared.all.items) |menu| if (menu.window()) |own| if (own.id() == window) return menu;
        var root: c.Window = undefined;
        var parent: c.Window = undefined;
        var children: [*c]c.Window = null;
        var count: c_uint = 0;
        // Windows may disappear meanwhile
        const old_handler = c.XSetErrorHandler(ignoreError);
        defer _ = c.XSetErrorHandler(old_handler);
        if (c.XQueryTree(display, window, &root, &parent, &children, &count) == 0 or children == null) return null;
        defer _ = c.XFree(children);
        var i: usize = count;
        while (i > 0) {
            i -= 1;
            var attributes: c.XWindowAttributes = undefined;
            if (c.XGetWindowAttributes(display, children[i], &attributes) == 0 or attributes.map_state != c.IsViewable) continue;
            const place: Rect = .{ .x = attributes.x, .y = attributes.y, .w = attributes.width, .h = attributes.height };
            if (!place.contains(x, y)) continue;
            if (findMenu(shared, display, children[i], x - place.x, y - place.y)) |menu| return menu;
        }
        return null;
    }

    fn ignoreError(_: ?*c.Display, _: [*c]c.XErrorEvent) callconv(.c) c_int {
        return 0;
    }
};

/// The window that shows an item while it is dragged.
const Icon = struct {
    host: *Host,
    item: *const Item,
    window: c.Window,
    place: Rect,
    /// In its own menu.
    size: [2]i32,
    is_green: bool = false,
    is_copy: bool,

    fn create(item: *const Item, place: Rect, is_copy: bool) Icon {
        const host = item.menu.shared.host;
        const root = c.XRootWindow(host.display, host.context.screen_number);
        var icon: Icon = .{ .host = host, .item = item, .window = host.createWindow(root, place, true, 0), .place = place, .size = .{ place.w, place.h }, .is_copy = is_copy };
        icon.show();
        icon.map();
        return icon;
    }

    fn destroy(icon: Icon) void {
        _ = c.XDestroyWindow(icon.host.display, icon.window);
    }

    fn map(icon: Icon) void {
        _ = c.XMapRaised(icon.host.display, icon.window);
    }

    fn unmap(icon: Icon) void {
        _ = c.XUnmapWindow(icon.host.display, icon.window);
        _ = c.XFlush(icon.host.display);
    }

    fn show(icon: Icon) void {
        const image = render.Image.create(@intCast(icon.place.w), @intCast(icon.place.h), .rgb) catch common.oom();
        defer image.release();
        var item = icon.item.*;
        // It has no arrow
        if (icon.is_copy) item.submenu = null;
        item.paint(.init(image), .{ .x = 0, .y = 0, .w = icon.place.w, .h = icon.place.h });
        const pixmap = icon.host.upload(image);
        _ = c.XSetWindowBackgroundPixmap(icon.host.display, icon.window, pixmap);
        _ = c.XFreePixmap(icon.host.display, pixmap);
        _ = c.XClearWindow(icon.host.display, icon.window);
    }

    /// It is as wide as the menu below, and only moves up and down there.
    fn follow(icon: *Icon, target: Target, offset: [2]c_int) void {
        var place = icon.place;
        place.x = target.point[0] - offset[0];
        place.y = target.point[1] - offset[1];
        place.w, place.h = icon.size;
        if (target.menu) |menu| {
            place.x = menu.origin()[0];
            place.w = menu.drawing.?.place.w;
        }
        icon.setCursor(target.menu != null);
        const is_resized = place.w != icon.place.w;
        icon.place = place;
        _ = c.XMoveResizeWindow(icon.host.display, icon.window, place.x, place.y, @intCast(place.w), @intCast(place.h));
        if (is_resized) icon.show();
    }

    /// Green where the item can be dropped.
    fn setCursor(icon: *Icon, green: bool) void {
        if (icon.is_green == green) return;
        icon.is_green = green;
        var front = std.mem.zeroes(c.XColor);
        if (green) {
            front.red = 0x4500;
            front.green = 0xb000;
            front.blue = 0x4500;
        }
        var back = std.mem.zeroes(c.XColor);
        back.red = 0xffff;
        back.green = 0xffff;
        back.blue = 0xffff;
        _ = c.XRecolorCursor(icon.host.display, dragCursor(icon.host.display), &front, &back);
    }

    /// Back to where it came from.
    fn slide(icon: Icon, to: [2]c_int) void {
        const dx = to[0] - icon.place.x;
        const dy = to[1] - icon.place.y;
        const steps: c_int = @intCast(@min(25, @max(@abs(dx), @abs(dy))));
        var i: c_int = 0;
        while (i <= steps) : (i += 1) {
            const n = @max(1, steps);
            _ = c.XMoveWindow(icon.host.display, icon.window, icon.place.x + @divTrunc(dx * i, n), icon.place.y + @divTrunc(dy * i, n));
            _ = c.XFlush(icon.host.display);
            c.wusleep(800);
        }
    }
};

var drag_cursor: c.Cursor = c.None;

fn dragCursor(display: *c.Display) c.Cursor {
    if (drag_cursor == c.None) drag_cursor = c.XCreateFontCursor(display, c.XC_left_ptr);
    return drag_cursor;
}

fn grabPointer(display: *c.Display) void {
    const root = c.XDefaultRootWindow(display);
    const mask = c.ButtonPressMask | c.ButtonReleaseMask | c.ButtonMotionMask;
    _ = c.XGrabPointer(display, root, c.False, mask, c.GrabModeAsync, c.GrabModeAsync, c.None, dragCursor(display), c.CurrentTime);
}

/// For what else happens while something is dragged.
fn pass(event: *c.XEvent) void {
    if (event.type == c.ButtonPress) return;
    if (host_zig.HandleSectionEvent(event) == 0) _ = c.WMHandleEvent(event);
}

fn pointer(display: *c.Display) [2]c_int {
    const root = c.XDefaultRootWindow(display);
    var window: c.Window = undefined;
    var x: c_int = 0;
    var y: c_int = 0;
    var unused: c_int = 0;
    var mask: c_uint = 0;
    _ = c.XQueryPointer(display, root, &window, &window, &x, &y, &unused, &unused, &mask);
    return .{ x, y };
}

/// On the screen.
fn positionOf(display: *c.Display, window: c.Window) [2]c_int {
    var x: c_int = 0;
    var y: c_int = 0;
    var child: c.Window = undefined;
    _ = c.XTranslateCoordinates(display, window, c.XDefaultRootWindow(display), 0, 0, &x, &y, &child);
    return .{ x, y };
}

fn widgetClass() c.W_Class {
    const static = struct {
        var class: c.W_Class = 0;
    };
    if (static.class == 0) static.class = c.W_RegisterUserWidget();
    return static.class;
}

/// The window manager shows it like a submenu, without a title bar.
fn writeAttributes(display: *c.Display, window: c.Window) void {
    const atom = c.XInternAtom(display, "_GNUSTEP_WM_ATTR", c.False);
    const has_style = 1 << 0;
    const has_level = 1 << 1;
    const data = [9]c_long{ has_style | has_level, c.WMBorderlessWindowMask, c.WMSubmenuWindowLevel, 0, 0, 0, 0, 0, 0 };
    _ = c.XChangeProperty(display, window, atom, atom, 32, c.PropModeReplace, @ptrCast(&data), data.len);
}
