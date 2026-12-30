//! The windows of the dialogs: puts the widgets on the screen and tells them what
//! the user does.

const std = @import("std");
const common = @import("common.zig");
const timers = @import("timers.zig");
const c = common.c;
const x11 = @import("x11/events.zig");
const gpa = common.gpa;
const fonts = @import("fonts.zig");
const loop = @import("loop.zig");
const input = @import("x11/input.zig");
const inputmethod = @import("x11/inputmethod.zig");
const present = @import("x11/present.zig");
const properties = @import("x11/properties.zig");
const selection = @import("x11/selection.zig");
const balloonpaint = @import("balloonpaint.zig");
const cores = @import("x11/window.zig");
const cursors = @import("x11/cursors.zig");
const focus = @import("focus.zig");
const framewin = @import("framewin.zig");
const keyboard = @import("x11/keyboard.zig");
const manage = @import("manage.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const stacking = @import("stacking.zig");
const unmanage = @import("unmanage.zig");
const window_zig = @import("window.zig");
const windowframe = @import("windowframe.zig");
const windowplace = @import("windowplace.zig");
const xinerama = @import("xinerama.zig");
const render = @import("render");
const ui = @import("ui");

/// All that are open.
var windows: std.ArrayList(*DialogWindow) = .empty;
/// While it is there, the others do not get anything.
var modal: ?*DialogWindow = null;

/// Sizes grow with the font of the system.
pub const Scale = struct {
    width: c_int,
    height: c_int,

    pub fn current() Scale {
        const font = fonts.system(.normal, 0);
        return .{ .width = font.width("abcdefghijklmnopqrstuvwxyz"), .height = font.height };
    }

    pub fn x(scale: Scale, value: i32) i32 {
        return scaled(value, 177, scale.width);
    }

    pub fn y(scale: Scale, value: i32) i32 {
        return scaled(value, 15, scale.height);
    }

    fn scaled(value: i32, base: f64, now: c_int) i32 {
        return @trunc(@as(f64, @floatFromInt(value)) / base * @as(f64, @floatFromInt(now)) + 0.5);
    }
};

/// Of the managed window.
const outer_events = c.KeyPressMask | c.FocusChangeMask;

const events = c.ButtonPressMask | c.ButtonReleaseMask | c.PointerMotionMask |
    c.EnterWindowMask | c.LeaveWindowMask;

pub const DialogWindow = struct {
    /// None if there is no window manager.
    screen: ?*screens.Screen,
    context: *c.RContext,
    panel: ui.Panel,
    window: c.Window = c.None,
    /// The one that the window manager knows, around the other one. It grabs the
    /// buttons there to notice clicks, which come to the inner window later.
    outer: c.Window = c.None,
    picture: ?present.Picture = null,
    managed: ?*window_zig.Window = null,
    /// The window that it is about.
    owner: c.Window = c.None,
    /// Whether it gets the keys as soon as it is visible.
    takes_focus: bool = true,
    /// The list of a pop-up button.
    menu: ?present.Picture = null,
    input: inputmethod.Context = .{},
    blink_timer: timers.Timer = 0,
    /// For what is repeated while the mouse holds something.
    tick_timer: timers.Timer = 0,
    tick_delay: c_int = 0,
    pointer: Pointer = .normal,
    /// The widget with the hint that is visible, or will be after the timer.
    hint: ?*ui.Widget = null,
    hint_timer: timers.Timer = 0,
    hint_window: c.Window = c.None,
    last_hint: c.Time = 0,
    last_press: struct { time: c.Time = 0, x: i32 = 0, y: i32 = 0, clicks: u32 = 0 } = .{},

    /// What the button for it in the title bar does.
    on_close: ?Call = null,
    /// How many calls are still handling events of it.
    busy: u32 = 0,
    destroyer: ?Call = null,

    const Pointer = enum { normal, text, hidden };

    const Call = struct {
        context: *anyopaque,
        call: *const fn (context: *anyopaque) void,

        fn init(context: anytype, comptime function: fn (@TypeOf(context)) void) Call {
            return .{ .context = @ptrCast(context), .call = struct {
                fn call(data: *anyopaque) void {
                    function(@ptrCast(@alignCast(data)));
                }
            }.call };
        }
    };

    pub fn init(dialog: *DialogWindow, screen: *screens.Screen, w: i32, h: i32) void {
        dialog.initAlone(screen.rcontext.?, w, h);
        dialog.screen = screen;
    }

    /// For one that nobody manages, see `runAlone`.
    pub fn initAlone(dialog: *DialogWindow, context: *c.RContext, w: i32, h: i32) void {
        dialog.* = .{ .screen = null, .context = context, .panel = undefined };
        dialog.panel.init(w, h) catch common.oom();
        dialog.panel.host = .{
            .context = @ptrCast(dialog),
            .ownSelection = ownSelection,
            .requestSelection = requestSelection,
            .openMenu = openMenu,
            .updateMenu = updateMenu,
            .closeMenu = closeMenu,
        };
    }

    pub fn deinit(dialog: *DialogWindow) void {
        dialog.panel.deinit();
    }

    /// In the middle of the screen where the pointer is.
    pub fn show(dialog: *DialogWindow, title: ?[*:0]const u8) void {
        const screen = dialog.screen.?;
        const image = dialog.panel.image;
        const place = xinerama.wGetPointToCenterRectInHead(screen, xinerama.wGetHeadForPointerLocation(screen), image.width, image.height);
        dialog.showAt(title, place.x, place.y);
    }

    pub fn showAt(dialog: *DialogWindow, title: ?[*:0]const u8, x: c_int, y: c_int) void {
        const screen = dialog.screen.?;
        const w: c_int = dialog.panel.image.width;
        const h: c_int = dialog.panel.image.height;
        dialog.create(0, 0, 0);
        dialog.outer = present.wrap(screen, dialog.window, w, h);
        if (dialog.panel.hasFields()) dialog.input = .init(dialog.outer);
        if (dialog.owner != c.None) properties.setTransientFor(dialog.outer, dialog.owner);

        const managed = manage.wManageInternalWindow(screen, dialog.outer, dialog.owner, title, x, y, w, h);
        dialog.managed = managed;
        // Selected whenever the window is mapped
        managed.*.event_mask = outer_events | dialog.input.events();
        windowplace.wWindowMap(managed);
        // It could not have the focus before
        if (dialog.takes_focus) focus.wSetFocusTo(screen, managed);
    }

    fn create(dialog: *DialogWindow, x: i32, y: i32, more_events: c_long) void {
        const image = dialog.panel.image;
        dialog.window = present.createWindow(dialog.context, "dialog", .{ .x = x, .y = y, .w = image.width, .h = image.height }, events | more_events);
        dialog.picture = present.Picture.show(dialog.context, dialog.window, image);
        _ = dialog.panel.takeDamage();
        dialog.setPointer(.normal);
        windows.append(gpa, dialog) catch common.oom();
    }

    /// Of a dialog that is visible. The function may destroy it.
    pub fn setClose(dialog: *DialogWindow, context: anytype, comptime function: fn (@TypeOf(context)) void) void {
        dialog.on_close = .init(context, function);
        const managed = dialog.managed.?;
        managed.user_flags.no_closable = false;
        managed.defined_user_flags.no_closable = true;
        managed.user_flags.no_close_button = false;
        managed.defined_user_flags.no_close_button = true;
        if (@hasDecl(c, "XKB_BUTTON_HINT")) framewin.wFrameWindowHideButton(managed.frame, framewin.features.language_button);
        windowframe.wWindowUpdateButtonImages(managed);
        framewin.wFrameWindowShowButton(managed.frame, framewin.features.right_button);
        managed.frame.*.on_click_right = clickClose;
    }

    fn clickClose(_: ?*cores.Core, data: ?*anyopaque, _: ?*x11.Event) callconv(.c) void {
        for (windows.items) |dialog| if (@as(?*anyopaque, @ptrCast(dialog.managed)) == data) {
            if (dialog.waits()) return;
            if (dialog.on_close) |on_close| on_close.call(on_close.context);
            return;
        };
    }

    /// Brings one that is visible to the front.
    pub fn raise(dialog: *DialogWindow) void {
        const managed = dialog.managed orelse return;
        stacking.wRaiseFrame(managed.frame.*.core);
        focus.wSetFocusTo(dialog.screen.?, managed);
    }

    pub fn hide(dialog: *DialogWindow) void {
        const index = std.mem.findScalar(*DialogWindow, windows.items, dialog) orelse return;
        _ = windows.swapRemove(index);
        dialog.stopBlinking();
        dialog.setTick(null);
        dialog.setHint(null, 0);
        dialog.input.deinit();
        closeMenu(dialog);
        if (dialog.managed) |managed| unmanage.wUnmanageWindow(managed, c.False, c.False);
        dialog.managed = null;
        if (dialog.picture) |picture| picture.release();
        dialog.picture = null;
        present.wDestroyPopup(dialog.window);
        dialog.window = c.None;
        if (dialog.outer != c.None) present.wDestroyPopup(dialog.outer);
        dialog.outer = c.None;
    }

    /// Until this is true. The window manager keeps working in the meantime, but
    /// other dialogs have to wait.
    pub fn runUntil(dialog: *DialogWindow, done: *const bool) void {
        const before = modal;
        modal = dialog;
        defer modal = before;
        while (!done.*) handleNext();
    }

    /// Shows it in the middle of the first screen until this is true.
    pub fn runAlone(dialog: *DialogWindow, done: *const bool) void {
        const image = dialog.panel.image;
        const w, const h = present.screenSize(dialog.context);
        dialog.create(@divTrunc(w - image.width, 2), @divTrunc(h - image.height, 2), outer_events);
        present.raise(dialog.window);
        input.focus(dialog.window);
        while (!done.*) {
            var event: x11.Event = undefined;
            x11.next(&event);
            if (event.type == c.KeyPress) dialog.handleKey(&event) else _ = wDialogHandleEvent(&event);
        }
        dialog.hide();
    }

    /// Like `runUntil`, but the other dialogs can be used.
    pub fn runAmongOthers(done: *const bool) void {
        while (!done.*) handleNext();
    }

    fn handleNext() void {
        var event = loop.nextEvent();
        x11.wHandleEvent(&event);
    }

    fn waits(dialog: *const DialogWindow) bool {
        return modal != null and modal != dialog;
    }

    fn handle(dialog: *DialogWindow, event: ui.Event) void {
        dialog.hold();
        defer dialog.letGo();
        dialog.panel.handle(event) catch common.oom();
        dialog.update();
        dialog.setTick(dialog.panel.delay());
        // A field may have appeared
        if (dialog.panel.has_keys and dialog.window != c.None and dialog.blink_timer == 0) dialog.startBlinking();
    }

    /// It is not destroyed before `letGo`, which has to follow.
    pub fn hold(dialog: *DialogWindow) void {
        dialog.busy += 1;
    }

    pub fn letGo(dialog: *DialogWindow) void {
        dialog.busy -= 1;
        if (dialog.busy > 0) return;
        const destroy = dialog.destroyer orelse return;
        destroy.call(destroy.context);
    }

    /// Hides it and calls the function to destroy it as soon as nothing uses it
    /// any more: it may be an action of a widget that wants this.
    pub fn close(dialog: *DialogWindow, context: anytype, comptime function: fn (@TypeOf(context)) void) void {
        dialog.hide();
        if (dialog.busy == 0) return function(context);
        dialog.destroyer = .init(context, function);
    }

    fn setTick(dialog: *DialogWindow, delay: ?c_int) void {
        if (dialog.window == c.None and delay != null) return;
        if (dialog.tick_timer != 0) {
            // Not from the beginning whenever the mouse moves
            if (dialog.tick_delay == delay) return;
            timers.stop(&dialog.tick_timer);
        }
        dialog.tick_delay = delay orelse return;
        dialog.tick_timer = timers.start(dialog.tick_delay, dialog, tick);
    }

    fn tick(dialog: *DialogWindow) void {
        dialog.tick_timer = 0;
        dialog.handle(.tick);
    }

    // Hints

    const hint_delay = 500;
    /// So soon after another one there is no delay.
    const hint_pause = 150;

    fn setHint(dialog: *DialogWindow, hint: ?*ui.Widget, time: c.Time) void {
        if (dialog.hint == hint) return;
        dialog.hint = hint;
        timers.stop(&dialog.hint_timer);
        if (dialog.hint_window != c.None) {
            present.wDestroyPopup(dialog.hint_window);
            dialog.hint_window = c.None;
            dialog.last_hint = time;
        }
        if (hint == null or dialog.screen == null or preferences.help_balloon == 0) return;
        if (dialog.last_hint != 0 and time -% dialog.last_hint <= hint_pause)
            dialog.showHint()
        else
            dialog.hint_timer = timers.start(hint_delay, dialog, waitedForHint);
    }

    fn waitedForHint(dialog: *DialogWindow) void {
        dialog.hint_timer = 0;
        dialog.showHint();
    }

    fn showHint(dialog: *DialogWindow) void {
        const hint = dialog.hint.?;
        var place = hint.place;
        const x, const y = present.origin(dialog.context, dialog.window);
        place.x += x;
        place.y += y;
        dialog.hint_window = present.createWindow(dialog.context, "hint", .{ .x = x, .y = y, .w = 1, .h = 1 }, 0);
        balloonpaint.showBubble(dialog.screen.?, dialog.hint_window, place, fonts.system(.normal, 0), hint.hint);
    }

    /// Shows what has changed.
    pub fn update(dialog: *DialogWindow) void {
        const part = dialog.panel.takeDamage() orelse return;
        if (dialog.picture) |picture| picture.update(dialog.panel.image, part);
    }

    fn setPointer(dialog: *DialogWindow, pointer: Pointer) void {
        dialog.pointer = pointer;
        cursors.wShowCursor(dialog.window, switch (pointer) {
            .normal => cursors.shapes.normal,
            .text => cursors.shapes.text,
            .hidden => cursors.shapes.empty,
        });
    }

    /// How many there were at the same place without a pause.
    fn countClicks(dialog: *DialogWindow, event: *const x11.Event) u32 {
        const last = dialog.last_press;
        const soon = event.time -% last.time <= @as(c.Time, @intCast(preferences.dblclick_time));
        const near = @abs(event.x - last.x) < 4 and @abs(event.y - last.y) < 4;
        const clicks = if (soon and near) last.clicks + 1 else 1;
        dialog.last_press = .{ .time = event.time, .x = event.x, .y = event.y, .clicks = clicks };
        return clicks;
    }

    fn handlePointer(dialog: *DialogWindow, event: *const x11.Event) void {
        switch (event.type) {
            c.ButtonPress => switch (event.button) {
                c.Button1 => dialog.handle(.{ .press = .{ .x = event.x, .y = event.y, .clicks = dialog.countClicks(event) } }),
                c.Button2 => dialog.handle(.{ .middle = .{ .x = event.x, .y = event.y } }),
                c.Button4, c.Button5 => dialog.handle(.{ .wheel = .{
                    .x = event.x,
                    .y = event.y,
                    .up = event.button == c.Button4,
                    .step = if (event.state & c.ControlMask != 0) .page else if (event.state & c.ShiftMask != 0) .line else .some,
                } }),
                else => {},
            },
            c.ButtonRelease => if (event.button == @as(c_uint, if (dialog.panel.held_by_middle) c.Button2 else c.Button1)) dialog.handle(.{ .release = .{ .x = event.x, .y = event.y } }),
            c.MotionNotify => {
                const point: ui.Event.Point = .{ .x = event.x, .y = event.y, .clicks = dialog.last_press.clicks };
                const pointer: Pointer = switch (dialog.panel.pointerAt(point)) {
                    .normal => .normal,
                    .text => .text,
                };
                if (pointer != dialog.pointer) dialog.setPointer(pointer);
                if (dialog.panel.held == null) dialog.setHint(dialog.panel.hintAt(point), event.time);
                dialog.handle(.{ .motion = point });
            },
            else => unreachable,
        }
    }

    fn handleKey(dialog: *DialogWindow, event: *x11.Event) void {
        var symbol: c.KeySym = c.NoSymbol;
        var buffer: [64]u8 = undefined;
        const text = dialog.input.lookup(event, &symbol, &buffer);
        defer inputmethod.Context.free(text, &buffer);
        const plain = keyboard.wKeysymOfEvent(event);
        const key: ui.Key = .{
            .symbol = switch (symbol) {
                c.XK_Return, c.XK_KP_Enter => .enter,
                c.XK_Escape => .escape,
                c.XK_Tab, c.XK_ISO_Left_Tab => .tab,
                c.XK_Left, c.XK_KP_Left => .left,
                c.XK_Right, c.XK_KP_Right => .right,
                c.XK_Up, c.XK_KP_Up => .up,
                c.XK_Down, c.XK_KP_Down => .down,
                c.XK_Home, c.XK_KP_Home => .home,
                c.XK_End, c.XK_KP_End => .end,
                c.XK_Page_Up, c.XK_KP_Page_Up => .page_up,
                c.XK_Page_Down, c.XK_KP_Page_Down => .page_down,
                c.XK_BackSpace => .backspace,
                c.XK_Delete, c.XK_KP_Delete => .delete,
                else => .other,
            },
            .shift = event.state & c.ShiftMask != 0,
            .control = event.state & c.ControlMask != 0,
            .letter = if (plain >= 'a' and plain <= 'z') @intCast(plain) else null,
            .text = text,
            .time = @truncate(event.time),
        };
        if (dialog.panel.focus != null and dialog.pointer == .text) dialog.setPointer(.hidden);
        if (dialog.blink_timer != 0) dialog.startBlinking();
        dialog.handle(.{ .key = key });
    }

    // Focus

    fn handleFocus(dialog: *DialogWindow, has_keys: bool) void {
        dialog.input.setFocus(has_keys);
        if (has_keys) dialog.startBlinking() else dialog.stopBlinking();
        dialog.handle(.{ .focus = has_keys });
    }

    /// It is visible at first.
    fn startBlinking(dialog: *DialogWindow) void {
        dialog.stopBlinking();
        if (dialog.panel.focus != null) dialog.blink_timer = timers.start(ui.Panel.blink_on_ms, dialog, blink);
    }

    fn stopBlinking(dialog: *DialogWindow) void {
        timers.stop(&dialog.blink_timer);
    }

    fn blink(dialog: *DialogWindow) void {
        dialog.blink_timer = timers.start(dialog.panel.blink(), dialog, blink);
        dialog.update();
    }

    // The list of a pop-up button. The dialog keeps getting the events of the
    // mouse, because the button was pressed in its window.

    fn openMenu(context: *anyopaque, image: *render.Image, wanted: render.Rect) render.Rect {
        const dialog: *DialogWindow = @ptrCast(@alignCast(context));
        const x, const y = present.origin(dialog.context, dialog.window);
        _, const screen_h = present.screenSize(dialog.context);
        var place = wanted;
        // All of it has to be visible
        place.y = @max(0, @min(y + wanted.y, screen_h - wanted.h)) - y;
        const window = present.createWindow(dialog.context, "menu", .{ .x = x + place.x, .y = y + place.y, .w = place.w, .h = place.h }, 0);
        dialog.menu = present.Picture.show(dialog.context, window, image);
        present.raise(window);
        return place;
    }

    fn updateMenu(context: *anyopaque, image: *render.Image, part: render.Rect) void {
        const dialog: *DialogWindow = @ptrCast(@alignCast(context));
        if (dialog.menu) |menu| menu.update(image, part);
    }

    fn closeMenu(context: *anyopaque) void {
        const dialog: *DialogWindow = @ptrCast(@alignCast(context));
        const menu = dialog.menu orelse return;
        dialog.menu = null;
        menu.release();
        present.wDestroyPopup(menu.window);
    }

    // The selection

    fn ownSelection(context: *anyopaque) void {
        const dialog: *DialogWindow = @ptrCast(@alignCast(context));
        selection.own(dialog.window);
    }

    fn requestSelection(context: *anyopaque) void {
        const dialog: *DialogWindow = @ptrCast(@alignCast(context));
        selection.request(dialog.window);
    }
};

/// Whether the event was for a dialog and for nobody else. Keys come later, when
/// it is clear that they are no shortcuts.
pub fn wDialogHandleEvent(event: *const x11.Event) c.Bool {
    const dialog = for (windows.items) |dialog| {
        if (dialog.window == event.window or dialog.outer == event.window) break dialog;
    } else return c.False;
    // What the grab catches is for the window manager
    if (dialog.outer == event.window and event.type != c.FocusIn and event.type != c.FocusOut) return c.False;
    switch (event.type) {
        c.ButtonPress, c.ButtonRelease, c.MotionNotify => if (!dialog.waits()) dialog.handlePointer(event),
        c.EnterNotify => if (!dialog.waits()) {
            dialog.setHint(dialog.panel.hintAt(.{ .x = event.x, .y = event.y }), event.time);
        },
        c.LeaveNotify => dialog.setHint(null, event.time),
        c.FocusIn, c.FocusOut => {
            dialog.handleFocus(event.type == c.FocusIn);
            return c.False;
        },
        c.SelectionNotify => {
            var buffer: selection.Buffer = undefined;
            if (selection.receive(event, &buffer)) |text| dialog.handle(.{ .paste = text });
        },
        c.SelectionRequest => selection.send(event, dialog.panel.selectedText()),
        c.SelectionClear => dialog.handle(.selection_lost),
        else => return c.False,
    }
    return c.True;
}

/// Whether the window is one of a dialog.
pub fn wDialogHandleKey(window: *const window_zig.Window, event: *x11.Event) c.Bool {
    for (windows.items) |dialog| if (dialog.managed == window) {
        if (!dialog.waits()) dialog.handleKey(event);
        return c.True;
    };
    return c.False;
}
