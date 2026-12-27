//! Shows widgets of the toolkit in windows of WINGs, which is still there for the windows themselves and
//! for colors.

const std = @import("std");
const common = @import("common.zig");
const fontsettings = @import("fontsettings");
const inputmethod = @import("inputmethod.zig");
const selection = @import("selection.zig");
const render = @import("render");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const Rect = render.Rect;

/// The section that is visible.
var current: ?*Host = null;
/// All that have been visible.
var hosts: std.ArrayList(*Host) = .empty;
/// Whether the window of WPrefs gets the keys.
var main_has_keys = false;
/// While it is there, the user cannot do anything in the other windows.
var modal: ?*Host = null;

/// The one with all sections.
pub var main_window: *c.WMWindow = undefined;
/// Of the frame around the sections in it. The edges at its sides are outside of the window.
pub const frame_width = 524;
const section_place: Rect = .{ .x = 0, .y = 107, .w = 520, .h = 231 };

/// A section, as the main window sees it. Each exists once.
pub const Section = struct {
    title: [:0]const u8,
    description: [:0]const u8,
    /// The name of its image.
    icon: [:0]const u8,
    /// Has to be called before the others.
    create: *const fn (window: *c.WMWindow) void,
    store: *const fn () void,
    show: *const fn () void,
    /// The next one is visible already.
    hide: *const fn () void,
    close: *const fn () void,

    /// The contents have to have these declarations: `title`, `description`, `icon`, `create`, `load`
    /// and `store`. If there is a `close`, it is called before WPrefs ends. A `ready` is called when the
    /// section can be seen the first time, and `shown` and `hidden` whenever it appears and disappears.
    pub fn of(comptime Contents: type) Section {
        const functions = struct {
            var host: Host = undefined;
            var contents: Contents = undefined;

            fn create(window: *c.WMWindow) void {
                host.init(window, section_place) catch common.oom();
                contents.create(&host) catch common.oom();
                contents.load() catch common.oom();
                host.finish();
                if (@hasDecl(Contents, "ready")) {
                    // It may ask something
                    c.WMMapWidget(host.box);
                    contents.ready() catch common.oom();
                    host.update();
                }
            }

            fn store() void {
                contents.store();
            }

            fn show() void {
                current = &host;
                host.handleFocus(main_has_keys);
                if (@hasDecl(Contents, "shown")) contents.shown();
                c.WMMapWidget(host.box);
            }

            fn hide() void {
                c.WMUnmapWidget(host.box);
                if (current == &host) current = null;
                // Not for the fields: they are not finished by that
                host.panel.removeFocus();
                host.handleFocus(false);
                host.setHint(null);
                if (@hasDecl(Contents, "hidden")) contents.hidden();
            }

            fn close() void {
                if (@hasDecl(Contents, "close")) contents.close();
            }
        };
        return .{
            .title = Contents.title,
            .description = Contents.description,
            .icon = Contents.icon,
            .create = functions.create,
            .store = functions.store,
            .show = functions.show,
            .hide = functions.hide,
            .close = functions.close,
        };
    }
};

/// Those that come with WPrefs. The caller has to free the path.
pub fn locateImage(name: [*:0]const u8) ?[*:0]u8 {
    const complete = std.mem.concatWithSentinel(gpa, u8, &.{ std.mem.span(name), ".png" }, 0) catch common.oom();
    defer gpa.free(complete);
    const path: ?[*:0]u8 = c.WMPathForResourceOfType(complete, "images");
    if (path == null) common.warning(@src(), common.tr("could not locate image file %s"), .{name});
    return path;
}

pub const Host = struct {
    screen: *c.WMScreen,
    context: *c.RContext,
    display: *c.Display,
    box: *c.WMBox,
    panel: ui.Panel,
    font: *render.Font,
    /// A widget of WINGs. Null for a section.
    own_window: ?*anyopaque = null,
    has_keys: bool = false,
    wells: std.ArrayList(*Well) = .empty,
    /// The page to which the visible ones belong.
    page: ?usize = null,
    /// Inside of the box.
    window: c.Window = c.None,
    /// What it shows. The server repaints it.
    pixmap: c.Pixmap = c.None,
    /// The list of a pop-up button.
    menu: c.Window = c.None,
    /// Where the section was on the screen when the list was opened.
    menu_origin: [2]c_int = .{ 0, 0 },
    input: ?inputmethod.Context = null,
    blink_timer: c.WMHandlerID = null,
    /// For what is repeated while the mouse holds something.
    tick_timer: c.WMHandlerID = null,
    cursor: Cursor = .normal,
    /// The balloons of WINGs need widgets of WINGs, which are never visible.
    hints: std.AutoHashMapUnmanaged(*ui.Widget, *c.WMView) = .empty,
    hint: ?*c.WMView = null,
    last_press: struct { time: c.Time = 0, x: i32 = 0, y: i32 = 0, clicks: u32 = 0 } = .{},

    const events = c.ButtonPressMask | c.ButtonReleaseMask | c.PointerMotionMask | c.LeaveWindowMask;

    /// The window has to have its size already. After all widgets are there, `finish` has to be called.
    pub fn initWindow(host: *Host, window: *anyopaque) error{OutOfMemory}!void {
        try host.init(window, null);
        host.own_window = window;
    }

    /// Only for one with a window of its own, which has to be destroyed after it. Not from inside of its
    /// own events.
    pub fn deinit(host: *Host) void {
        std.debug.assert(host.wells.items.len == 0);
        if (std.mem.findScalar(*Host, hosts.items, host)) |i| _ = hosts.orderedRemove(i);
        host.setHint(null);
        host.hints.deinit(gpa);
        host.stopBlinking();
        host.setTick(null);
        if (host.input) |input| input.deinit();
        host.panel.deinit();
        if (host.window != c.None) _ = c.XDestroyWindow(host.display, host.window);
        if (host.pixmap != c.None) _ = c.XFreePixmap(host.display, host.pixmap);
    }

    /// After its own window has got another size.
    pub fn resize(host: *Host, w: i32, h: i32) error{OutOfMemory}!void {
        try host.panel.resize(w, h);
        if (host.window == c.None) return;
        _ = c.XFreePixmap(host.display, host.pixmap);
        host.pixmap = host.upload(host.panel.image);
        _ = host.panel.takeDamage();
        _ = c.XSetWindowBackgroundPixmap(host.display, host.window, host.pixmap);
        _ = c.XResizeWindow(host.display, host.window, @intCast(w), @intCast(h));
        _ = c.XClearWindow(host.display, host.window);
    }

    /// Without a place it takes the whole parent.
    fn init(host: *Host, parent: ?*anyopaque, wanted: ?Rect) error{OutOfMemory}!void {
        const screen = c.WMWidgetScreen(parent).?;
        const box = c.WMCreateBox(parent) orelse return error.OutOfMemory;
        if (wanted) |place| {
            c.WMMoveWidget(box, place.x, place.y);
            c.WMResizeWidget(box, @intCast(place.w), @intCast(place.h));
        } else c.WMSetViewExpandsToParent(viewOf(box), 0, 0, 0, 0);
        host.* = .{
            .screen = screen,
            .context = c.WMScreenRContext(screen),
            .display = c.WMScreenDisplay(screen).?,
            .box = box,
            .panel = undefined,
            .font = systemFont(screen, 0),
        };
        try host.panel.init(@intCast(c.WMWidgetWidth(box)), @intCast(c.WMWidgetHeight(box)));
        host.panel.lists_take_keys = true;
        host.panel.pages_take_keys = false;
        host.panel.host = .{
            .context = @ptrCast(host),
            .ownSelection = ownSelection,
            .requestSelection = requestSelection,
            .openMenu = openMenu,
            .updateMenu = updateMenu,
            .closeMenu = closeMenu,
            .scrollMenu = scrollMenu,
        };
    }

    /// After all widgets are there.
    pub fn finish(host: *Host) void {
        // No field has the keys before a click
        host.panel.focus = null;
        c.WMRealizeWidget(host.box);
        const image = host.panel.image;
        host.window = host.createWindow(c.WMWidgetXID(host.box), .{ .x = 0, .y = 0, .w = image.width, .h = image.height }, false, events);
        host.pixmap = host.upload(image);
        _ = host.panel.takeDamage();
        _ = c.XSetWindowBackgroundPixmap(host.display, host.window, host.pixmap);
        // The wells are beside it
        _ = c.XLowerWindow(host.display, host.window);
        _ = c.XMapWindow(host.display, host.window);
        host.showWells();
        hosts.append(gpa, host) catch common.oom();
    }

    fn topLevel(host: *const Host) c.Window {
        return c.WMWidgetXID(host.own_window orelse main_window);
    }

    /// The user has to finish this one before anything else, which is when `done` is true.
    pub fn runUntil(host: *Host, done: *const bool) void {
        const before = modal;
        modal = host;
        defer modal = before;
        while (!done.*) {
            var event: c.XEvent = undefined;
            c.WMNextEvent(host.display, &event);
            if (!handleEvent(&event)) _ = c.WMHandleEvent(&event);
        }
        // There may be no event for the end of what the mouse was doing
        host.panel.releaseMouse();
    }

    fn owns(host: *const Host, window: c.Window) bool {
        return window == host.window or window == host.topLevel() or window == c.WMWidgetXID(host.box);
    }

    // For the contents

    /// A color that the user can change, on the pages where new widgets go.
    pub fn addWell(host: *Host, place: Rect) error{OutOfMemory}!*Well {
        const well = try gpa.create(Well);
        const widget = c.WMCreateColorWell(host.box) orelse return error.OutOfMemory;
        well.* = .{ .host = host, .widget = widget, .pages = host.panel.adding_to };
        c.WMResizeWidget(widget, @intCast(place.w), @intCast(place.h));
        c.WMMoveWidget(widget, place.x, place.y);
        try host.wells.append(gpa, well);
        return well;
    }

    fn showWells(host: *Host) void {
        const page = host.panel.page;
        if (host.page == page) return;
        host.page = page;
        for (host.wells.items) |well| {
            const pages = well.pages orelse ui.onPage(page);
            if (pages.isSet(page)) c.WMMapWidget(well.widget) else c.WMUnmapWidget(well.widget);
        }
    }

    /// A frame. The result gives the places of what is inside.
    pub fn addFrame(host: *Host, place: Rect, title: [*:0]const u8) error{OutOfMemory}!Group {
        const text = if (title[0] == 0) "" else common.tr(title);
        return .{ .host = host, .frame = try host.panel.addFrame(place, text, host.font) };
    }

    /// One of those that come with WPrefs.
    pub fn loadImage(host: *Host, name: [*:0]const u8) ?*render.Image {
        const image = host.loadFile(name) orelse return null;
        removeShades(image);
        return image;
    }

    /// One that is part of the program.
    pub fn imageOf(host: *Host, xpm: []const [*:0]const u8) *render.Image {
        return @ptrCast(c.RGetImageFromXPMData(host.context, @ptrCast(@constCast(xpm.ptr))) orelse common.oom());
    }

    /// One with half-transparent parts.
    pub fn loadShades(host: *Host, name: [*:0]const u8) ?*render.Image {
        return host.loadFile(name);
    }

    /// The pictures look as in the sections of WINGs, where a pixel is visible or not.
    pub fn removeShades(image: *render.Image) void {
        if (image.format != .rgba) return;
        for (0..image.h()) |y| {
            const pixels: [][4]u8 = @ptrCast(image.row(y));
            for (pixels) |*pixel| pixel[3] = if (pixel[3] > 127) 255 else 0;
        }
    }

    fn loadFile(host: *Host, name: [*:0]const u8) ?*render.Image {
        const path = locateImage(name) orelse return null;
        defer c.wfree(path);
        const image = c.RLoadImage(host.context, path, 0);
        if (image == null) common.warning(@src(), common.tr("could not load icon file %s"), .{path});
        return @ptrCast(image);
    }

    /// One that is different while it is selected. Its name ends with an "s" then.
    pub fn loadChoice(host: *Host, comptime name: []const u8, number: usize) ui.Button.Images {
        var buffer: [16]u8 = undefined;
        return .{
            .normal = host.loadImage(std.fmt.bufPrintSentinel(&buffer, name ++ "{d}", .{number}, 0) catch unreachable),
            .selected = host.loadImage(std.fmt.bufPrintSentinel(&buffer, name ++ "{d}s", .{number}, 0) catch unreachable),
        };
    }

    /// For something that can be switched off: the image is crossed out then.
    pub fn loadToggle(host: *Host, name: [*:0]const u8) error{OutOfMemory}!ui.Button.Images {
        const image = host.loadFile(name) orelse return .{ .normal = null, .edge = .sunken };
        const off: *c.RImage = c.RCloneImage(@ptrCast(image)) orelse return error.OutOfMemory;
        c.RCombineImageWithColor(off, &.{ .red = 0xae, .green = 0xaa, .blue = 0xae, .alpha = 0 });
        if (host.loadFile("xis")) |cross| {
            defer c.RReleaseImage(@ptrCast(cross));
            c.RCombineImagesWithOpaqueness(off, @ptrCast(cross), 180);
        }
        removeShades(image);
        removeShades(@ptrCast(off));
        return .{ .normal = @ptrCast(off), .selected = image, .edge = .sunken };
    }

    /// The title above a list.
    pub fn addTitle(host: *Host, place: Rect, title: [*:0]const u8) error{OutOfMemory}!void {
        _ = try host.panel.addLabel(place, .{
            .text = common.tr(title),
            .font = host.boldFontOfSize(12),
            .alignment = .center,
            .color = ui.colors.white,
            .background = ui.colors.dark_gray,
            .relief = .sunken,
        });
    }

    /// Any font, in the way WINGs understands its name. The caller has to close it.
    pub fn openFont(host: *Host, name: [*:0]const u8) ?*render.Font {
        const font = c.WMCreateFont(host.screen, name) orelse return null;
        defer c.WMReleaseFont(font);
        return openSame(host.screen, font) catch null;
    }

    /// The font for text of this size, which stays open.
    pub fn fontOfSize(host: *Host, size: c_int) *render.Font {
        return systemFont(host.screen, size);
    }

    pub fn boldFontOfSize(host: *Host, size: c_int) *render.Font {
        return sameFont(host.screen, c.WMBoldSystemFontOfSize(host.screen, size) orelse c.WMDefaultBoldSystemFont(host.screen).?);
    }

    // Windows

    pub fn createWindow(host: *Host, parent: c.Window, place: Rect, is_popup: bool, mask: c_long) c.Window {
        var attributes: c.XSetWindowAttributes = undefined;
        attributes.override_redirect = @intFromBool(is_popup);
        attributes.event_mask = mask;
        attributes.colormap = host.context.cmap;
        attributes.background_pixel = host.context.black;
        attributes.border_pixel = host.context.black;
        return c.XCreateWindow(
            host.display,
            parent,
            place.x,
            place.y,
            @intCast(place.w),
            @intCast(place.h),
            0,
            host.context.depth,
            c.InputOutput,
            host.context.visual,
            c.CWOverrideRedirect | c.CWEventMask | c.CWColormap | c.CWBackPixel | c.CWBorderPixel,
            &attributes,
        );
    }

    pub fn upload(host: *Host, image: *render.Image) c.Pixmap {
        var pixmap: c.Pixmap = c.None;
        if (c.RConvertImage(host.context, @ptrCast(image), &pixmap) == 0) common.oom();
        return pixmap;
    }

    /// Shows what has changed. Only necessary outside of an event of the section.
    pub fn update(host: *Host) void {
        if (host.window != c.None) host.showWells();
        const part = host.panel.takeDamage() orelse return;
        const image = host.panel.image;
        const r = part.intersect(.{ .x = 0, .y = 0, .w = image.width, .h = image.height });
        if (r.isEmpty() or host.window == c.None) return;
        const w: c_uint = @intCast(r.w);
        const h: c_uint = @intCast(r.h);
        const copy = c.RGetSubImage(@ptrCast(image), r.x, r.y, w, h) orelse common.oom();
        defer c.RReleaseImage(copy);
        const pixmap = host.upload(@ptrCast(copy));
        defer _ = c.XFreePixmap(host.display, pixmap);
        _ = c.XCopyArea(host.display, pixmap, host.pixmap, host.context.copy_gc, 0, 0, w, h, r.x, r.y);
        // Setting it again makes the server notice that it is different
        _ = c.XSetWindowBackgroundPixmap(host.display, host.window, host.pixmap);
        _ = c.XClearArea(host.display, host.window, r.x, r.y, w, h, c.False);
    }

    const Cursor = enum { normal, text, hidden };

    fn setCursor(host: *Host, cursor: Cursor) void {
        if (host.cursor == cursor) return;
        host.cursor = cursor;
        const shape = switch (cursor) {
            .normal => {
                _ = c.XUndefineCursor(host.display, host.window);
                return;
            },
            .text => c.XCreateFontCursor(host.display, c.XC_xterm),
            .hidden => blk: {
                const empty = c.XCreateBitmapFromData(host.display, host.window, &[_]u8{0}, 1, 1);
                defer _ = c.XFreePixmap(host.display, empty);
                var color = std.mem.zeroes(c.XColor);
                break :blk c.XCreatePixmapCursor(host.display, empty, empty, &color, &color, 0, 0);
            },
        };
        _ = c.XDefineCursor(host.display, host.window, shape);
        // The window keeps it
        _ = c.XFreeCursor(host.display, shape);
    }

    // Events

    fn handle(host: *Host, event: ui.Event) void {
        host.panel.handle(event) catch common.oom();
        host.update();
        host.setTick(host.panel.delay());
        if (host.has_keys and host.blink_timer == null) host.startBlinking();
    }

    fn setTick(host: *Host, delay: ?c_int) void {
        // Not from the beginning whenever the mouse moves
        if (delay != null and host.tick_timer != null) return;
        if (host.tick_timer != null) c.WMDeleteTimerHandler(host.tick_timer);
        host.tick_timer = if (delay) |time| c.WMAddTimerHandler(time, tick, host) else null;
    }

    fn tick(data: ?*anyopaque) callconv(.c) void {
        const host: *Host = @ptrCast(@alignCast(data));
        host.tick_timer = null;
        host.handle(.tick);
    }

    /// How many there were at the same place without a pause.
    fn countClicks(host: *Host, event: *const c.XButtonEvent) u32 {
        const last = host.last_press;
        const soon = event.time -% last.time <= @as(c.Time, @intCast(c.WINGsConfiguration.doubleClickDelay));
        const near = @abs(event.x - last.x) < 4 and @abs(event.y - last.y) < 4;
        const clicks = if (soon and near) last.clicks + 1 else 1;
        host.last_press = .{ .time = event.time, .x = event.x, .y = event.y, .clicks = clicks };
        return clicks;
    }

    fn handlePress(host: *Host, event: *const c.XButtonEvent) void {
        host.setHint(null);
        switch (event.button) {
            c.Button1 => host.handle(.{ .press = .{ .x = event.x, .y = event.y, .clicks = host.countClicks(event) } }),
            c.Button2 => host.handle(.{ .middle = .{ .x = event.x, .y = event.y } }),
            c.Button4, c.Button5 => host.handle(.{ .wheel = .{
                .x = event.x,
                .y = event.y,
                .up = event.button == c.Button4,
                .step = if (event.state & c.ControlMask != 0) .page else if (event.state & c.ShiftMask != 0) .line else .some,
            } }),
            else => {},
        }
    }

    fn handleMotion(host: *Host, event: *const c.XMotionEvent) void {
        const point: ui.Event.Point = .{ .x = event.x, .y = event.y, .clicks = host.last_press.clicks };
        host.setCursor(switch (host.panel.pointerAt(point)) {
            .normal => .normal,
            .text => .text,
        });
        if (host.panel.held == null) host.setHint(host.panel.hintAt(point));
        host.handle(.{ .motion = point });
    }

    fn handleKey(host: *Host, event: *c.XKeyEvent) void {
        if (host.input == null) host.input = .init(host.display, host.topLevel());
        var buffer: [64]u8 = undefined;
        const key = host.input.?.lookup(event, &buffer);
        defer inputmethod.Context.free(key.text, &buffer);
        if (host.panel.focus != null and host.cursor == .text) host.setCursor(.hidden);
        if (host.blink_timer != null) host.startBlinking();
        host.handle(.{ .key = key });
    }

    fn handleFocus(host: *Host, focus: bool) void {
        host.has_keys = focus;
        if (host.input) |input| input.setFocus(focus);
        if (!focus) host.stopBlinking();
        host.handle(.{ .focus = focus });
    }

    /// It is visible at first.
    fn startBlinking(host: *Host) void {
        host.stopBlinking();
        if (host.panel.focus != null) host.blink_timer = c.WMAddTimerHandler(ui.Panel.blink_on_ms, blink, host);
    }

    fn stopBlinking(host: *Host) void {
        if (host.blink_timer != null) c.WMDeleteTimerHandler(host.blink_timer);
        host.blink_timer = null;
    }

    fn blink(data: ?*anyopaque) callconv(.c) void {
        const host: *Host = @ptrCast(@alignCast(data));
        host.blink_timer = c.WMAddTimerHandler(host.panel.blink(), blink, host);
        host.update();
    }

    fn setHint(host: *Host, wanted: ?*ui.Widget) void {
        const view = if (wanted) |widget| host.viewForHint(widget) else null;
        if (host.hint == view) return;
        if (host.hint) |old| c.W_BalloonHandleLeaveView(old);
        host.hint = view;
        if (view) |new| c.W_BalloonHandleEnterView(new);
    }

    fn viewForHint(host: *Host, widget: *ui.Widget) *c.WMView {
        const entry = host.hints.getOrPut(gpa, widget) catch common.oom();
        if (!entry.found_existing) {
            const frame = c.WMCreateFrame(host.box) orelse common.oom();
            c.WMRealizeWidget(frame);
            const view = viewOf(frame);
            const text = gpa.dupeSentinel(u8, widget.hint, 0) catch common.oom();
            defer gpa.free(text);
            c.WMSetBalloonTextForView(text, view);
            entry.value_ptr.* = view;
        }
        const view = entry.value_ptr.*;
        const place = widget.place;
        c.W_MoveView(view, place.x, place.y);
        c.W_ResizeView(view, @intCast(place.w), @intCast(place.h));
        return view;
    }

    // The list of a pop-up button. The section keeps getting the events of the mouse, because the
    // button was pressed in its window.

    fn openMenu(context: *anyopaque, image: *render.Image, wanted: Rect) Rect {
        const host: *Host = @ptrCast(@alignCast(context));
        const root = c.XRootWindow(host.display, host.context.screen_number);
        var x: c_int = 0;
        var y: c_int = 0;
        var child: c.Window = c.None;
        _ = c.XTranslateCoordinates(host.display, host.window, root, 0, 0, &x, &y, &child);
        host.menu_origin = .{ x, y };
        host.menu = host.createWindow(root, .{ .x = x + wanted.x, .y = y + wanted.y, .w = wanted.w, .h = wanted.h }, true, 0);
        host.showMenu(image);
        _ = c.XMapRaised(host.display, host.menu);
        return wanted;
    }

    /// What is chosen now stays above the button, so a part of the list can be outside.
    fn scrollMenu(context: *anyopaque, place: Rect, y: i32) i32 {
        const host: *Host = @ptrCast(@alignCast(context));
        const last = c.XDisplayHeight(host.display, host.context.screen_number) - 1;
        const mouse = host.menu_origin[1] + y;
        const top = host.menu_origin[1] + place.y;
        const bottom = top + place.h;
        const distance = if (mouse >= last and bottom > last)
            @max(-5, last - bottom)
        else if (mouse <= 1 and top < 1)
            @min(5, 1 - top)
        else
            return 0;
        _ = c.XMoveWindow(host.display, host.menu, host.menu_origin[0] + place.x, top + distance);
        return distance;
    }

    /// The server keeps the picture as long as the window shows it.
    fn showMenu(host: *Host, image: *render.Image) void {
        const pixmap = host.upload(image);
        _ = c.XSetWindowBackgroundPixmap(host.display, host.menu, pixmap);
        _ = c.XFreePixmap(host.display, pixmap);
        _ = c.XClearWindow(host.display, host.menu);
    }

    fn updateMenu(context: *anyopaque, image: *render.Image, _: Rect) void {
        const host: *Host = @ptrCast(@alignCast(context));
        host.showMenu(image);
    }

    fn closeMenu(context: *anyopaque) void {
        const host: *Host = @ptrCast(@alignCast(context));
        _ = c.XDestroyWindow(host.display, host.menu);
        host.menu = c.None;
    }

    // The selection

    fn ownSelection(context: *anyopaque) void {
        const host: *Host = @ptrCast(@alignCast(context));
        selection.own(host.display, host.window);
    }

    fn requestSelection(context: *anyopaque) void {
        const host: *Host = @ptrCast(@alignCast(context));
        selection.request(host.display, host.window);
    }
};

/// What has to be done later.
pub const Callback = struct {
    context: *anyopaque,
    call: *const fn (context: *anyopaque) void,

    pub fn init(context: anytype, comptime function: fn (@TypeOf(context)) void) Callback {
        return .{ .context = @ptrCast(context), .call = struct {
            fn call(data: *anyopaque) void {
                function(@ptrCast(@alignCast(data)));
            }
        }.call };
    }

    pub fn run(callback: Callback) void {
        callback.call(callback.context);
    }
};

/// The only widget of WINGs in a section: colors can be dragged from one to another, also those of the
/// color panel.
pub const Well = struct {
    host: *Host,
    widget: *c.WMColorWell,
    pages: ?ui.Pages,
    action: ?Callback = null,

    /// Valid until it changes.
    pub fn color(well: *const Well) *c.WMColor {
        return c.WMGetColorWellColor(well.widget).?;
    }

    pub fn setColor(well: *Well, new: *c.WMColor) void {
        c.WMSetColorWellColor(well.widget, new);
    }

    /// The function is called when the user has chosen another color.
    pub fn onChange(well: *Well, context: anytype, comptime function: fn (@TypeOf(context)) void) void {
        well.action = .init(context, function);
        c.WMAddNotificationObserver(notice, well, c.WMColorWellDidChangeNotification, well.widget);
    }

    fn notice(data: ?*anyopaque, _: ?*c.WMNotification) callconv(.c) void {
        const well: *Well = @ptrCast(@alignCast(data));
        well.action.?.run();
        well.host.update();
    }
};

/// What is inside of a frame.
pub const Group = struct {
    host: *Host,
    frame: *ui.Widget,

    /// The place is relative to the frame.
    pub fn at(group: Group, x: i32, y: i32, w: i32, h: i32) Rect {
        return .{ .x = group.frame.place.x + x, .y = group.frame.place.y + y, .w = w, .h = h };
    }

    pub fn addSwitch(group: Group, place: Rect, text: [*:0]const u8) error{OutOfMemory}!*ui.Widget {
        return group.host.panel.addButton(place, .{ .kind = .@"switch", .text = common.tr(text), .font = group.host.font }, null);
    }

    pub fn addRadio(group: Group, place: Rect, number: usize, text: [*:0]const u8) error{OutOfMemory}!*ui.Widget {
        return group.host.panel.addButton(place, .{ .kind = .radio, .group = number, .text = common.tr(text), .font = group.host.font }, null);
    }

    /// One of several pictures of which one is selected.
    pub fn addPicture(group: Group, place: Rect, number: usize, images: ui.Button.Images, action: ?ui.Action) error{OutOfMemory}!*ui.Widget {
        return group.host.panel.addButton(place, .{ .kind = .radio, .group = number, .text = "", .font = group.host.font, .images = images }, action);
    }

    /// A button that stays pushed. The text is below the picture.
    pub fn addToggle(group: Group, place: Rect, images: ui.Button.Images, text: [*:0]const u8) error{OutOfMemory}!*ui.Widget {
        const translated = if (text[0] == 0) "" else common.tr(text);
        return group.host.panel.addButton(place, .{ .kind = .@"switch", .text = translated, .font = group.host.fontOfSize(10), .images = images }, null);
    }

    pub fn addImage(group: Group, place: Rect, name: [*:0]const u8) error{OutOfMemory}!void {
        _ = try group.host.panel.addLabel(place, .{ .font = group.host.font, .image = group.host.loadImage(name) });
    }
};

pub fn viewOf(widget: *anyopaque) *c.WMView {
    const any: *c.W_WidgetType = @ptrCast(@alignCast(widget));
    return any.view.?;
}

var opened: std.StringHashMapUnmanaged(*render.Font) = .empty;

/// The one of WINGs. Size 0 is the usual one.
fn systemFont(screen: *c.WMScreen, size: c_int) *render.Font {
    return sameFont(screen, c.WMSystemFontOfSize(screen, size) orelse c.WMDefaultSystemFont(screen).?);
}

/// It stays open. The one of WINGs is released.
fn sameFont(screen: *c.WMScreen, font: *c.WMFont) *render.Font {
    defer c.WMReleaseFont(font);
    const name = nameOf(font);
    if (opened.get(name)) |old| return old;
    if (opened.count() == 0) {
        const display = c.WMScreenDisplay(screen).?;
        render.setFontSettings(fontsettings.read(display, c.XDefaultScreen(display)));
    }
    const new = openSame(screen, font) catch render.Font.open("sans serif:pixelsize=12") catch {
        common.warning(@src(), common.tr("could not load font: %s."), .{name.ptr});
        c.exit(1);
    };
    opened.put(gpa, gpa.dupe(u8, name) catch common.oom(), new) catch common.oom();
    return new;
}

fn openSame(screen: *c.WMScreen, font: *c.WMFont) error{ OutOfMemory, FontNotFound }!*render.Font {
    const name = nameOf(font);
    const suffix = if (c.WMIsAntialiasingEnabled(screen) != 0 or std.mem.find(u8, name, ":antialias=") != null) "" else ":antialias=false";
    const complete = try std.fmt.allocPrintSentinel(gpa, "{s}{s}", .{ name, suffix }, 0);
    defer gpa.free(complete);
    return render.Font.open(complete);
}

fn nameOf(font: *c.WMFont) [:0]const u8 {
    return std.mem.span(@as([*:0]const u8, c.WMGetFontName(font)));
}

/// Whether it is something that the user does in a window that has to wait for another one.
fn isBlocked(event: *const c.XEvent) bool {
    const host = modal orelse return false;
    return switch (event.type) {
        c.KeyPress, c.KeyRelease, c.ButtonPress, c.ButtonRelease, c.MotionNotify, c.FocusIn, c.FocusOut => !host.owns(event.xany.window),
        else => false,
    };
}

/// Whether the event is finished, else it is for WINGs.
pub fn handleEvent(event: *c.XEvent) bool {
    if (isBlocked(event)) return true;
    switch (event.type) {
        c.ButtonPress, c.ButtonRelease => selection.last_time = event.xbutton.time,
        c.KeyPress => {
            selection.last_time = event.xkey.time;
            const host = hostInside(event.xkey.display.?, event.xkey.window) orelse return false;
            if (c.XFilterEvent(event, c.None) == 0) host.handleKey(&event.xkey);
            return true;
        },
        c.FocusIn, c.FocusOut => {
            const change = event.xfocus;
            // The keys may move between the windows inside
            if (change.detail == c.NotifyInferior or change.detail == c.NotifyPointer) return false;
            const focus = event.type == c.FocusIn;
            if (change.window == c.WMWidgetXID(main_window)) main_has_keys = focus;
            if (hostOf(change.window)) |host| host.handleFocus(focus);
            return false;
        },
        else => {},
    }
    const host = for (hosts.items) |host| {
        if (host.window == event.xany.window) break host;
    } else return false;
    switch (event.type) {
        c.ButtonPress => host.handlePress(&event.xbutton),
        c.ButtonRelease => if (event.xbutton.button == @as(c_uint, if (host.panel.held_by_middle) c.Button2 else c.Button1))
            host.handle(.{ .release = .{ .x = event.xbutton.x, .y = event.xbutton.y } }),
        c.MotionNotify => host.handleMotion(&event.xmotion),
        c.LeaveNotify => host.setHint(null),
        c.SelectionNotify => {
            var buffer: selection.Buffer = undefined;
            if (selection.receive(&event.xselection, &buffer)) |text| host.handle(.{ .paste = text });
        },
        c.SelectionRequest => selection.send(&event.xselectionrequest, host.panel.selectedText()),
        c.SelectionClear => host.handle(.selection_lost),
        else => {},
    }
    return true;
}

/// The visible one of a window on the screen.
fn hostOf(window: c.Window) ?*Host {
    if (window == c.WMWidgetXID(main_window)) return current;
    return for (hosts.items) |host| {
        if (host.own_window != null and host.topLevel() == window) break host;
    } else null;
}

/// Text fields of WINGs take the keys to their own windows.
fn hostInside(display: *c.Display, window: c.Window) ?*Host {
    const view = c.W_GetViewForXWindow(display, window) orelse return null;
    return hostOf(c.WMViewXID(c.W_TopLevelOfView(view)));
}
