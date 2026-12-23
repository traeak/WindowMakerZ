//! Finds out what an event is about and tells those who want to know. What they do
//! then is not a matter of X, and is in event.c for the most part.

const common = @import("../common.zig");
const c = common.c;
const dragdrop = @import("dragdrop.zig");
const events = @import("events.zig");
const manager = @import("manager.zig");

/// The handlers may change the event, and may handle others meanwhile.
pub fn dispatch(event: *c.XEvent) void {
    noteTime(event);
    if (c.wDialogHandleEvent(event) != 0) return;

    switch (event.type) {
        c.MapRequest => c.wMapRequested(event.xmaprequest.parent, event.xmaprequest.window),
        c.ConfigureRequest => {
            const request = &event.xconfigurerequest;
            c.wClientConfigure(c.wWindowFor(request.window), request);
        },
        c.MapNotify => c.wWindowMapped(event.xmap.event),
        c.UnmapNotify => c.wWindowUnmapped(&event.xunmap),
        c.DestroyNotify => c.wWindowDestroyed(event.xdestroywindow.event, event.xdestroywindow.window),
        c.PropertyNotify => c.wPropertyChanged(&event.xproperty),
        c.ClientMessage => c.wMessageReceived(event),
        c.KeyPress => c.wKeyPressed(event),
        c.ButtonPress => c.wButtonPressed(event),
        c.MotionNotify => c.wPointerMoved(event),
        c.EnterNotify => entered(event),
        c.LeaveNotify => left(event),
        c.FocusIn => focused(event),
        c.Expose => exposed(event),
        c.VisibilityNotify => if (windowOf(event.xvisibility.window)) |window| {
            window.flags.obscured = event.xvisibility.state == c.VisibilityFullyObscured;
        },
        c.ColormapNotify => c.wColormapChanged(event),
        c.SelectionRequest => manager.answer(&event.xselectionrequest),
        c.SelectionClear => manager.lost(&event.xselectionclear),
        else => extension(event),
    }
}

/// Many requests need the time of the event that caused them. It is never
/// CurrentTime, which is not a time.
fn noteTime(event: *c.XEvent) void {
    c.w_global.timestamp.last_event = switch (event.type) {
        c.ButtonPress, c.ButtonRelease => event.xbutton.time,
        c.KeyPress, c.KeyRelease => event.xkey.time,
        c.MotionNotify => event.xmotion.time,
        c.PropertyNotify => event.xproperty.time,
        c.EnterNotify, c.LeaveNotify => event.xcrossing.time,
        c.SelectionClear => event.xselectionclear.time,
        c.SelectionRequest => event.xselectionrequest.time,
        c.SelectionNotify => event.xselection.time,
        else => return,
    };
    if (@hasDecl(c, "USE_DOCK_XDND") and event.type == c.SelectionNotify) dragdrop.receive(&event.xselection);
}

fn windowOf(window: c.Window) ?*c.WWindow {
    return c.wWindowFor(window);
}

fn objectOf(window: c.Window) ?*c.WObjDescriptor {
    return c.wObjectOf(window);
}

fn entered(event: *c.XEvent) void {
    const crossing = &event.xcrossing;
    var leave: c.XEvent = undefined;
    if (events.wTakeEvent(c.LeaveNotify, crossing.window, &leave) != 0) {
        // It has already left the window
        noteTime(&leave);
        if (leave.xcrossing.mode == crossing.mode and leave.xcrossing.detail == crossing.detail) return;
    }
    c.wPointerEntered(event);
}

fn left(event: *c.XEvent) void {
    const object = objectOf(event.xcrossing.window) orelse return;
    if (object.handle_leavenotify) |handle| handle(object, event);
}

/// Everything is painted again, so one of them is enough.
fn exposed(event: *c.XEvent) void {
    var other: c.XEvent = undefined;
    while (events.wTakeEvent(c.Expose, event.xexpose.window, &other) != 0) {}
    const object = objectOf(event.xexpose.window) orelse return;
    if (object.handle_expose) |handle| handle(object, event);
}

/// Some programs like to steal the focus. Only the last one counts.
fn focused(event: *c.XEvent) void {
    while (events.wTakeEvent(c.FocusIn, c.None, event) != 0) {}
    noteTime(event);
    _ = c.wDialogHandleEvent(event);
    const focus = &event.xfocus;
    if (focus.mode == c.NotifyGrab or focus.mode == c.NotifyUngrab or focus.detail > c.NotifyNonlinearVirtual) return;
    c.wFocusReceived(focus.window);
}

/// What became of a window that is not shown anymore, if there is more to come.
/// When it is gone, everybody knows about it afterwards.
export fn wFateOf(window: c.Window) c.w_fate {
    _ = c.XSync(c.dpy, c.False);
    var event: c.XEvent = undefined;
    if (events.wTakeEvent(c.DestroyNotify, window, &event) != 0) {
        dispatch(&event);
        return c.WFATE_DESTROYED;
    }
    if (events.wTakeEvent(c.ReparentNotify, window, &event) != 0) return c.WFATE_TAKEN;
    return c.WFATE_WITHDRAWN;
}

// Extensions. Their events have no fixed numbers.

fn extension(event: *c.XEvent) void {
    const known = &c.w_global.xext;
    const kind = event.type;
    if (@hasDecl(c, "USE_XSHAPE")) {
        if (known.shape.supported != 0 and kind == known.shape.event_base + c.ShapeNotify) shapeChanged(event);
    }
    if (known.xkb.supported != 0 and kind >= known.xkb.event_base and kind <= known.xkb.event_base + 255) {
        const keyboard: *c.XkbEvent = @ptrCast(event);
        switch (keyboard.any.xkb_type) {
            c.XkbNewKeyboardNotify => c.wKeyboardChanged(),
            c.XkbIndicatorStateNotify, c.XkbStateNotify => if (@hasDecl(c, "KEEP_XKB_LOCK_STATUS")) {
                // The second one comes when the language changes
                if (c.wPreferences.modelock != 0) c.wLanguageChanged();
            },
            else => {},
        }
    }
    if (@hasDecl(c, "USE_RANDR")) {
        if (known.randr.supported == 0) return;
        const resized = kind == known.randr.event_base + c.RRScreenChangeNotify;
        if (!resized and kind != known.randr.event_base + c.RRNotify) return;
        const screen: *c.WScreen = c.wScreenForRootWindow(event.xany.window) orelse return;
        if (screen.randr_state == null) return;
        // Xlib keeps the size of the screen
        if (resized) _ = c.XRRUpdateConfiguration(event);
        c.wMonitorsChanged(screen);
    }
}

/// Takes those that change nothing more.
fn shapeChanged(event: *c.XEvent) void {
    const shape: *c.XShapeEvent = @ptrCast(event);
    var next: c.XEvent = undefined;
    while (events.wTakeEvent(event.type, shape.window, &next) != 0) {
        const other: *const c.XShapeEvent = @ptrCast(&next);
        if (other.kind != c.ShapeBounding) continue;
        if (other.shaped != shape.shaped) {
            events.wPutBackEvent(&next);
            break;
        }
        shape.* = other.*;
    }

    const window = windowOf(shape.window) orelse return;
    if (shape.kind != c.ShapeBounding) return;
    if (shape.shaped != 0) {
        window.flags.shaped = true;
        c.wWindowSetShape(window);
    } else if (window.flags.shaped) {
        window.flags.shaped = false;
        c.wWindowClearShape(window);
    }
}
