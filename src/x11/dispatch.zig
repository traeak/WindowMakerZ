//! Finds out what an event is about and tells those who want to know. What they do
//! then is not a matter of X.

const common = @import("../common.zig");
const c = common.c;
const clicks = @import("../clicks.zig");
const client = @import("../client.zig");
const keys = @import("../keys.zig");
const messages = @import("../messages.zig");
const pointer = @import("../pointer.zig");
const windows = @import("../windows.zig");
const colormap = @import("colormap.zig");
const dialogwindow = @import("../dialogwindow.zig");
const display = @import("display.zig");
const dragdrop = @import("dragdrop.zig");
const events = @import("events.zig");
const global = @import("../global.zig");
const manager = @import("manager.zig");
const objects = @import("objects.zig");
const preferences = @import("../preferences.zig");
const randr = @import("../randr.zig");
const screens = @import("../screen.zig");
const shadows = @import("../shadow.zig");
const startup = @import("../startup.zig");
const window_zig = @import("../window.zig");
const x11_client = @import("client.zig");

/// The handlers may change the event, and may handle others meanwhile.
pub fn dispatch(event: *events.Event) void {
    noteTime(event);
    if (dialogwindow.wDialogHandleEvent(event)) return;

    const x11 = &event.x11;
    switch (event.type) {
        c.MapRequest => windows.mapRequested(x11.xmaprequest.parent, x11.xmaprequest.window),
        c.ConfigureRequest => {
            const wanted = x11.xconfigurerequest;
            const request: x11_client.ConfigureRequest = .{
                .window = wanted.window,
                .value_mask = wanted.value_mask,
                .x = wanted.x,
                .y = wanted.y,
                .width = wanted.width,
                .height = wanted.height,
                .border_width = wanted.border_width,
                .above = wanted.above,
                .detail = wanted.detail,
            };
            client.wClientConfigure(window_zig.wWindowFor(wanted.window), &request);
        },
        c.MapNotify => windows.mapped(x11.xmap.event),
        c.UnmapNotify => windows.unmapped(x11.xunmap.event, x11.xunmap.window, x11.xunmap.send_event != 0),
        c.DestroyNotify => windows.destroyed(x11.xdestroywindow.event, x11.xdestroywindow.window),
        c.PropertyNotify => windows.propertyChanged(event.window, x11.xproperty.atom),
        c.ClientMessage => messages.received(event),
        c.KeyPress => keys.pressed(event),
        c.ButtonPress => clicks.pressed(event),
        c.MotionNotify => pointer.moved(event),
        c.EnterNotify => entered(event),
        c.LeaveNotify => left(event),
        c.FocusIn => focused(event),
        c.Expose => exposed(event),
        c.VisibilityNotify => if (windowOf(event.window)) |window| {
            window.flags.obscured = x11.xvisibility.state == c.VisibilityFullyObscured;
        },
        c.ColormapNotify => colormap.changed(x11),
        c.SelectionRequest => manager.answer(&x11.xselectionrequest),
        c.SelectionClear => manager.lost(&x11.xselectionclear),
        else => extension(event),
    }
}

/// Many requests need the time of the event that caused them. It is never
/// CurrentTime, which is not a time.
fn noteTime(event: *events.Event) void {
    switch (event.type) {
        c.ButtonPress, c.ButtonRelease, c.KeyPress, c.KeyRelease, c.MotionNotify => {},
        c.PropertyNotify, c.EnterNotify, c.LeaveNotify => {},
        c.SelectionClear, c.SelectionRequest, c.SelectionNotify => {},
        else => return,
    }
    global.timestamp.last_event = event.time;
    if (@hasDecl(c, "USE_DOCK_XDND") and event.type == c.SelectionNotify) dragdrop.receive(&event.x11.xselection);
}

fn windowOf(window: c.Window) ?*window_zig.Window {
    return window_zig.wWindowFor(window);
}

fn objectOf(window: c.Window) ?*objects.Object {
    return objects.wObjectOf(window);
}

fn entered(event: *events.Event) void {
    var leave: events.Event = undefined;
    if (events.wTakeEvent(c.LeaveNotify, event.window, &leave)) {
        // It has already left the window
        noteTime(&leave);
        if (leave.mode == event.mode and leave.detail == event.detail) return;
    }
    pointer.entered(event);
}

fn left(event: *events.Event) void {
    const object = objectOf(event.window) orelse return;
    if (object.handle_leavenotify) |handle| handle(object, event);
}

/// Everything is painted again, so one of them is enough.
fn exposed(event: *events.Event) void {
    var other: events.Event = undefined;
    while (events.wTakeEvent(c.Expose, event.window, &other)) {}
    const object = objectOf(event.window) orelse return;
    if (object.handle_expose) |handle| handle(object, event);
}

/// Some programs like to steal the focus. Only the last one counts.
fn focused(event: *events.Event) void {
    while (events.wTakeEvent(c.FocusIn, c.None, event)) {}
    noteTime(event);
    _ = dialogwindow.wDialogHandleEvent(event);
    if (event.mode == c.NotifyGrab or event.mode == c.NotifyUngrab or event.detail > c.NotifyNonlinearVirtual) return;
    windows.focused(event.window);
}

pub const Fate = enum { withdrawn, destroyed, taken };

/// What became of a window that is not shown anymore, if there is more to come.
/// When it is gone, everybody knows about it afterwards.
pub fn wFateOf(window: c.Window) Fate {
    _ = c.XSync(display.dpy, c.False);
    var event: events.Event = undefined;
    if (events.wTakeEvent(c.DestroyNotify, window, &event)) {
        dispatch(&event);
        return .destroyed;
    }
    if (events.wTakeEvent(c.ReparentNotify, window, &event)) return .taken;
    return .withdrawn;
}

// Extensions. Their events have no fixed numbers.

fn extension(event: *events.Event) void {
    const known = &global.xext;
    const kind = event.type;
    if (@hasDecl(c, "USE_XSHAPE")) {
        if (known.shape.supported and kind == known.shape.event_base + c.ShapeNotify) shapeChanged(&event.x11);
    }
    if (known.xkb.supported and kind == known.xkb.event_base) {
        const keyboard: *c.XkbEvent = @ptrCast(&event.x11);
        switch (keyboard.any.xkb_type) {
            c.XkbNewKeyboardNotify => keys.keyboardChanged(),
            c.XkbIndicatorStateNotify, c.XkbStateNotify => if (@hasDecl(c, "KEEP_XKB_LOCK_STATUS")) {
                // The second one comes when the language changes
                if (preferences.modelock) keys.languageChanged();
            },
            else => {},
        }
    }
    if (@hasDecl(c, "USE_RANDR")) {
        if (!known.randr.supported) return;
        const resized = kind == known.randr.event_base + c.RRScreenChangeNotify;
        if (!resized and kind != known.randr.event_base + c.RRNotify) return;
        const screen: *screens.Screen = startup.wScreenForRootWindow(event.window) orelse return;
        if (screen.randr_state == null) return;
        // Xlib keeps the size of the screen
        if (resized) _ = c.XRRUpdateConfiguration(&event.x11);
        randr.monitorsChanged(screen);
    }
}

/// Takes those that change nothing more.
fn shapeChanged(event: *c.XEvent) void {
    const shape: *c.XShapeEvent = @ptrCast(event);
    var changes_input = shape.kind == c.ShapeInput;
    var next: c.XEvent = undefined;
    while (events.take(event.type, shape.window, &next)) {
        const other: *const c.XShapeEvent = @ptrCast(&next);
        if (other.kind == c.ShapeInput) changes_input = true;
        if (other.kind != c.ShapeBounding) continue;
        if (other.shaped != shape.shaped) {
            events.putBack(&next);
            break;
        }
        shape.* = other.*;
    }

    const window = windowOf(shape.window) orelse return;
    if (changes_input) shadows.passClicks(window);
    if (shape.kind != c.ShapeBounding) return;
    if (shape.shaped != 0) {
        window.flags.shaped = true;
        x11_client.wWindowSetShape(window);
    } else if (window.flags.shaped) {
        window.flags.shaped = false;
        x11_client.wWindowClearShape(window);
    }
}
