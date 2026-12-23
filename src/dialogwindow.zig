//! The windows of the dialogs: puts the widgets on the screen and tells them what
//! the user does.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const fonts = @import("fonts.zig");
const inputmethod = @import("inputmethod.zig");
const loop = @import("loop.zig");
const present = @import("present.zig");
const balloonpaint = @import("balloonpaint.zig");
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
    screen: ?*c.WScreen,
    context: *c.RContext,
    panel: ui.Panel,
    window: c.Window = c.None,
    /// The one that the window manager knows, around the other one. It grabs the
    /// buttons there to notice clicks, which come to the inner window later.
    outer: c.Window = c.None,
    picture: ?present.Picture = null,
    managed: ?*c.WWindow = null,
    /// The window that it is about.
    owner: c.Window = c.None,
    /// Whether it gets the keys as soon as it is visible.
    takes_focus: bool = true,
    /// The list of a pop-up button.
    menu: ?present.Picture = null,
    input: inputmethod.Context = .{},
    blink_timer: c.WMHandlerID = null,
    /// For what is repeated while the mouse holds something.
    tick_timer: c.WMHandlerID = null,
    tick_delay: c_int = 0,
    pointer: Pointer = .normal,
    /// The widget with the hint that is visible, or will be after the timer.
    hint: ?*ui.Widget = null,
    hint_timer: c.WMHandlerID = null,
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

    pub fn init(dialog: *DialogWindow, screen: *c.WScreen, w: i32, h: i32) void {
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
        const place = c.wGetPointToCenterRectInHead(screen, c.wGetHeadForPointerLocation(screen), image.width, image.height);
        dialog.showAt(title, place.x, place.y);
    }

    pub fn showAt(dialog: *DialogWindow, title: ?[*:0]const u8, x: c_int, y: c_int) void {
        const screen = dialog.screen.?;
        const w: c_int = dialog.panel.image.width;
        const h: c_int = dialog.panel.image.height;
        dialog.create(0, 0, 0);
        dialog.outer = c.XCreateSimpleWindow(c.dpy, screen.root_win, 0, 0, @intCast(w), @intCast(h), 0, 0, 0);
        _ = c.XReparentWindow(c.dpy, dialog.window, dialog.outer, 0, 0);
        _ = c.XMapWindow(c.dpy, dialog.window);
        if (dialog.panel.hasFields()) dialog.input = .init(dialog.outer);
        if (dialog.owner != c.None) _ = c.XSetTransientForHint(c.dpy, dialog.outer, dialog.owner);

        const managed = c.wManageInternalWindow(screen, dialog.outer, dialog.owner, title, x, y, w, h);
        dialog.managed = managed;
        // Selected whenever the window is mapped
        managed.*.event_mask = outer_events | dialog.input.events();
        c.wWindowMap(managed);
        // It could not have the focus before
        if (dialog.takes_focus) c.wSetFocusTo(screen, managed);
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
        if (@hasDecl(c, "XKB_BUTTON_HINT")) c.wFrameWindowHideButton(managed.frame, c.WFF_LANGUAGE_BUTTON);
        c.wWindowUpdateButtonImages(managed);
        c.wFrameWindowShowButton(managed.frame, c.WFF_RIGHT_BUTTON);
        managed.frame.*.on_click_right = clickClose;
    }

    fn clickClose(_: ?*c.WCoreWindow, data: ?*anyopaque, _: ?*c.XEvent) callconv(.c) void {
        for (windows.items) |dialog| if (@as(?*anyopaque, @ptrCast(dialog.managed)) == data) {
            if (dialog.waits()) return;
            if (dialog.on_close) |on_close| on_close.call(on_close.context);
            return;
        };
    }

    /// Brings one that is visible to the front.
    pub fn raise(dialog: *DialogWindow) void {
        const managed = dialog.managed orelse return;
        c.wRaiseFrame(managed.frame.*.core);
        c.wSetFocusTo(dialog.screen.?, managed);
    }

    pub fn hide(dialog: *DialogWindow) void {
        const index = std.mem.findScalar(*DialogWindow, windows.items, dialog) orelse return;
        _ = windows.swapRemove(index);
        dialog.stopBlinking();
        dialog.setTick(null);
        dialog.setHint(null, 0);
        dialog.input.deinit();
        closeMenu(dialog);
        if (dialog.managed) |managed| c.wUnmanageWindow(managed, c.False, c.False);
        dialog.managed = null;
        if (dialog.picture) |picture| picture.release();
        dialog.picture = null;
        _ = c.XDestroyWindow(c.dpy, dialog.window);
        dialog.window = c.None;
        if (dialog.outer != c.None) _ = c.XDestroyWindow(c.dpy, dialog.outer);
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
        const screen = dialog.context.screen_number;
        const x = @divTrunc(c.XDisplayWidth(c.dpy, screen) - image.width, 2);
        const y = @divTrunc(c.XDisplayHeight(c.dpy, screen) - image.height, 2);
        dialog.create(x, y, outer_events);
        _ = c.XMapRaised(c.dpy, dialog.window);
        _ = c.XSetInputFocus(c.dpy, dialog.window, c.RevertToParent, c.CurrentTime);
        while (!done.*) {
            var event: c.XEvent = undefined;
            _ = c.XNextEvent(c.dpy, &event);
            if (event.type == c.KeyPress) dialog.handleKey(&event.xkey) else _ = wDialogHandleEvent(&event);
        }
        dialog.hide();
    }

    /// Like `runUntil`, but the other dialogs can be used.
    pub fn runAmongOthers(done: *const bool) void {
        while (!done.*) handleNext();
    }

    fn handleNext() void {
        var event = loop.nextEvent();
        if (modal == null or !isForOldDialog(&event)) _ = c.WMHandleEvent(&event);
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
        if (dialog.panel.has_keys and dialog.window != c.None and dialog.blink_timer == null) dialog.startBlinking();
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
        if (dialog.tick_timer != null) {
            // Not from the beginning whenever the mouse moves
            if (dialog.tick_delay == delay) return;
            c.WMDeleteTimerHandler(dialog.tick_timer);
        }
        dialog.tick_timer = null;
        dialog.tick_delay = delay orelse return;
        dialog.tick_timer = c.WMAddTimerHandler(dialog.tick_delay, tick, dialog);
    }

    fn tick(data: ?*anyopaque) callconv(.c) void {
        const dialog: *DialogWindow = @ptrCast(@alignCast(data));
        dialog.tick_timer = null;
        dialog.handle(.tick);
    }

    // Hints

    const hint_delay = 500;
    /// So soon after another one there is no delay.
    const hint_pause = 150;

    fn setHint(dialog: *DialogWindow, hint: ?*ui.Widget, time: c.Time) void {
        if (dialog.hint == hint) return;
        dialog.hint = hint;
        if (dialog.hint_timer != null) c.WMDeleteTimerHandler(dialog.hint_timer);
        dialog.hint_timer = null;
        if (dialog.hint_window != c.None) {
            _ = c.XDestroyWindow(c.dpy, dialog.hint_window);
            dialog.hint_window = c.None;
            dialog.last_hint = time;
        }
        if (hint == null or dialog.screen == null or c.wPreferences.help_balloon == 0) return;
        if (dialog.last_hint != 0 and time -% dialog.last_hint <= hint_pause)
            dialog.showHint()
        else
            dialog.hint_timer = c.WMAddTimerHandler(hint_delay, waitedForHint, dialog);
    }

    fn waitedForHint(data: ?*anyopaque) callconv(.c) void {
        const dialog: *DialogWindow = @ptrCast(@alignCast(data));
        dialog.hint_timer = null;
        dialog.showHint();
    }

    fn showHint(dialog: *DialogWindow) void {
        const hint = dialog.hint.?;
        var place = hint.place;
        var x: c_int = 0;
        var y: c_int = 0;
        var child: c.Window = c.None;
        _ = c.XTranslateCoordinates(c.dpy, dialog.window, c.XRootWindow(c.dpy, dialog.context.screen_number), 0, 0, &x, &y, &child);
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
        const cursor = c.wPreferences.cursor[
            switch (pointer) {
                .normal => c.WCUR_NORMAL,
                .text => c.WCUR_TEXT,
                .hidden => c.WCUR_EMPTY,
            }
        ];
        _ = c.XDefineCursor(c.dpy, dialog.window, cursor);
    }

    /// How many there were at the same place without a pause.
    fn countClicks(dialog: *DialogWindow, event: *const c.XButtonEvent) u32 {
        const last = dialog.last_press;
        const soon = event.time -% last.time <= @as(c.Time, @intCast(c.wPreferences.dblclick_time));
        const near = @abs(event.x - last.x) < 4 and @abs(event.y - last.y) < 4;
        const clicks = if (soon and near) last.clicks + 1 else 1;
        dialog.last_press = .{ .time = event.time, .x = event.x, .y = event.y, .clicks = clicks };
        return clicks;
    }

    fn handlePointer(dialog: *DialogWindow, event: *const c.XEvent) void {
        const button = event.xbutton;
        switch (event.type) {
            c.ButtonPress => switch (button.button) {
                c.Button1 => dialog.handle(.{ .press = .{ .x = button.x, .y = button.y, .clicks = dialog.countClicks(&button) } }),
                c.Button2 => dialog.handle(.{ .middle = .{ .x = button.x, .y = button.y } }),
                c.Button4, c.Button5 => dialog.handle(.{ .wheel = .{
                    .x = button.x,
                    .y = button.y,
                    .up = button.button == c.Button4,
                    .step = if (button.state & c.ControlMask != 0) .page else if (button.state & c.ShiftMask != 0) .line else .some,
                } }),
                else => {},
            },
            c.ButtonRelease => if (button.button == c.Button1) dialog.handle(.{ .release = .{ .x = button.x, .y = button.y } }),
            c.MotionNotify => {
                const point: ui.Event.Point = .{ .x = event.xmotion.x, .y = event.xmotion.y, .clicks = dialog.last_press.clicks };
                const pointer: Pointer = switch (dialog.panel.pointerAt(point)) {
                    .normal => .normal,
                    .text => .text,
                };
                if (pointer != dialog.pointer) dialog.setPointer(pointer);
                if (dialog.panel.held == null) dialog.setHint(dialog.panel.hintAt(point), event.xmotion.time);
                dialog.handle(.{ .motion = point });
            },
            else => unreachable,
        }
    }

    fn handleKey(dialog: *DialogWindow, event: *c.XKeyEvent) void {
        var symbol: c.KeySym = c.NoSymbol;
        var buffer: [64]u8 = undefined;
        const text = dialog.input.lookup(event, &symbol, &buffer);
        defer inputmethod.Context.free(text, &buffer);
        const plain = c.XLookupKeysym(event, 0);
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
        if (dialog.blink_timer != null) dialog.startBlinking();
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
        if (dialog.panel.focus != null) dialog.blink_timer = c.WMAddTimerHandler(ui.Panel.blink_on_ms, blink, dialog);
    }

    fn stopBlinking(dialog: *DialogWindow) void {
        if (dialog.blink_timer != null) c.WMDeleteTimerHandler(dialog.blink_timer);
        dialog.blink_timer = null;
    }

    fn blink(data: ?*anyopaque) callconv(.c) void {
        const dialog: *DialogWindow = @ptrCast(@alignCast(data));
        dialog.blink_timer = c.WMAddTimerHandler(dialog.panel.blink(), blink, dialog);
        dialog.update();
    }

    // The list of a pop-up button. The dialog keeps getting the events of the
    // mouse, because the button was pressed in its window.

    fn openMenu(context: *anyopaque, image: *render.Image, wanted: render.Rect) render.Rect {
        const dialog: *DialogWindow = @ptrCast(@alignCast(context));
        const number = dialog.context.screen_number;
        var x: c_int = 0;
        var y: c_int = 0;
        var child: c.Window = c.None;
        _ = c.XTranslateCoordinates(c.dpy, dialog.window, c.XRootWindow(c.dpy, number), 0, 0, &x, &y, &child);
        var place = wanted;
        // All of it has to be visible
        place.y = @max(0, @min(y + wanted.y, c.XDisplayHeight(c.dpy, number) - wanted.h)) - y;
        const window = present.createWindow(dialog.context, "menu", .{ .x = x + place.x, .y = y + place.y, .w = place.w, .h = place.h }, 0);
        dialog.menu = present.Picture.show(dialog.context, window, image);
        _ = c.XMapRaised(c.dpy, window);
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
        _ = c.XDestroyWindow(c.dpy, menu.window);
    }

    // The selection

    fn ownSelection(context: *anyopaque) void {
        const dialog: *DialogWindow = @ptrCast(@alignCast(context));
        _ = c.XSetSelectionOwner(c.dpy, c.XA_PRIMARY, dialog.window, c.w_global.timestamp.last_event);
    }

    fn requestSelection(context: *anyopaque) void {
        const dialog: *DialogWindow = @ptrCast(@alignCast(context));
        dialog.requestAs(atom("UTF8_STRING"));
    }

    fn requestAs(dialog: *DialogWindow, target: c.Atom) void {
        _ = c.XConvertSelection(c.dpy, c.XA_PRIMARY, target, atom("WM_DIALOG_SELECTION"), dialog.window, c.w_global.timestamp.last_event);
    }

    fn receiveSelection(dialog: *DialogWindow, event: *const c.XSelectionEvent) void {
        if (event.property == c.None) {
            // Old programs know only this one
            if (event.target != c.XA_STRING) dialog.requestAs(c.XA_STRING);
            return;
        }
        var kind: c.Atom = c.None;
        var format: c_int = 0;
        var length: c_ulong = 0;
        var left: c_ulong = 0;
        var data: [*c]u8 = null;
        const longest = 16 * 1024;
        if (c.XGetWindowProperty(c.dpy, dialog.window, event.property, 0, longest / 4, c.True, c.AnyPropertyType, &kind, &format, &length, &left, &data) != c.Success) return;
        if (data == null) return;
        defer _ = c.XFree(data);
        if (format != 8) return;
        if (kind == c.XA_STRING) {
            var buffer: [2 * longest]u8 = undefined;
            dialog.handle(.{ .paste = inputmethod.fromLatin1(data[0..length], &buffer) });
        } else {
            dialog.handle(.{ .paste = data[0..length] });
        }
    }

    fn sendSelection(dialog: *DialogWindow, request: *const c.XSelectionRequestEvent) void {
        const utf8 = atom("UTF8_STRING");
        const targets = atom("TARGETS");
        // Without one, it is an old program
        const property = if (request.property != c.None) request.property else request.target;
        var answer = std.mem.zeroes(c.XEvent);
        answer.xselection = .{
            .type = c.SelectionNotify,
            .requestor = request.requestor,
            .selection = request.selection,
            .target = request.target,
            .property = property,
            .time = request.time,
        };
        const text = dialog.panel.selectedText();
        if (request.target == targets) {
            const known = [_]c.Atom{ targets, utf8, c.XA_STRING };
            _ = c.XChangeProperty(c.dpy, request.requestor, property, c.XA_ATOM, 32, c.PropModeReplace, @ptrCast(&known), known.len);
        } else if (request.target == utf8) {
            _ = c.XChangeProperty(c.dpy, request.requestor, property, utf8, 8, c.PropModeReplace, text.ptr, @intCast(text.len));
        } else if (request.target == c.XA_STRING) {
            const buffer = gpa.alloc(u8, text.len) catch common.oom();
            defer gpa.free(buffer);
            const latin = inputmethod.toLatin1(text, buffer);
            _ = c.XChangeProperty(c.dpy, request.requestor, property, c.XA_STRING, 8, c.PropModeReplace, latin.ptr, @intCast(latin.len));
        } else {
            answer.xselection.property = c.None;
        }
        _ = c.XSendEvent(c.dpy, request.requestor, c.False, 0, &answer);
    }
};

fn atom(name: [*:0]const u8) c.Atom {
    return c.XInternAtom(c.dpy, name, c.False);
}

extern fn W_GetViewForXWindow(display: *c.Display, window: c.Window) ?*anyopaque;

/// For the dialogs that are still those of WINGs.
fn isForOldDialog(event: *const c.XEvent) bool {
    return switch (event.type) {
        c.KeyPress, c.KeyRelease, c.ButtonPress, c.ButtonRelease, c.MotionNotify => W_GetViewForXWindow(c.dpy.?, event.xany.window) != null,
        else => false,
    };
}

/// Whether the event was for a dialog and for nobody else. Keys come later, when
/// it is clear that they are no shortcuts.
export fn wDialogHandleEvent(event: *const c.XEvent) c.Bool {
    const dialog = for (windows.items) |dialog| {
        if (dialog.window == event.xany.window or dialog.outer == event.xany.window) break dialog;
    } else return c.False;
    // What the grab catches is for the window manager
    if (dialog.outer == event.xany.window and event.type != c.FocusIn and event.type != c.FocusOut) return c.False;
    switch (event.type) {
        c.ButtonPress, c.ButtonRelease, c.MotionNotify => if (!dialog.waits()) dialog.handlePointer(event),
        c.EnterNotify => if (!dialog.waits()) {
            const crossing = event.xcrossing;
            dialog.setHint(dialog.panel.hintAt(.{ .x = crossing.x, .y = crossing.y }), crossing.time);
        },
        c.LeaveNotify => dialog.setHint(null, event.xcrossing.time),
        c.FocusIn, c.FocusOut => {
            dialog.handleFocus(event.type == c.FocusIn);
            return c.False;
        },
        c.SelectionNotify => dialog.receiveSelection(&event.xselection),
        c.SelectionRequest => dialog.sendSelection(&event.xselectionrequest),
        c.SelectionClear => dialog.handle(.selection_lost),
        else => return c.False,
    }
    return c.True;
}

/// Whether the window is one of a dialog.
export fn wDialogHandleKey(window: *const c.WWindow, event: *c.XKeyEvent) c.Bool {
    for (windows.items) |dialog| if (dialog.managed == window) {
        if (!dialog.waits()) dialog.handleKey(event);
        return c.True;
    };
    return c.False;
}
