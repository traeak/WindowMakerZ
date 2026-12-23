//! The windows of the dialogs: puts the widgets on the screen and tells them what
//! the user does.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const loop = @import("loop.zig");
const present = @import("present.zig");
const render = @import("render");
const ui = @import("ui");

/// All that are open.
var windows: std.ArrayList(*DialogWindow) = .empty;
/// While it is there, the others do not get anything.
var modal: ?*DialogWindow = null;

pub const DialogWindow = struct {
    screen: *c.WScreen,
    panel: ui.Panel,
    window: c.Window = c.None,
    picture: ?present.Picture = null,
    managed: ?*c.WWindow = null,

    pub fn init(dialog: *DialogWindow, screen: *c.WScreen, w: i32, h: i32) void {
        dialog.* = .{ .screen = screen, .panel = undefined };
        dialog.panel.init(w, h) catch common.oom();
    }

    pub fn deinit(dialog: *DialogWindow) void {
        dialog.panel.deinit();
    }

    /// In the middle of the screen where the pointer is.
    pub fn show(dialog: *DialogWindow, title: ?[*:0]const u8) void {
        const screen = dialog.screen;
        const w: c_int = dialog.panel.image.width;
        const h: c_int = dialog.panel.image.height;
        dialog.window = c.XCreateSimpleWindow(c.dpy, screen.root_win, 0, 0, @intCast(w), @intCast(h), 0, 0, screen.black_pixel);
        dialog.picture = present.Picture.show(screen, dialog.window, dialog.panel.image);
        _ = dialog.panel.takeDamage();
        windows.append(common.gpa, dialog) catch common.oom();

        const place = c.wGetPointToCenterRectInHead(screen, c.wGetHeadForPointerLocation(screen), w, h);
        const managed = c.wManageInternalWindow(screen, dialog.window, c.None, title, place.x, place.y, w, h);
        dialog.managed = managed;
        // Selected whenever the window is mapped
        managed.*.event_mask = c.KeyPressMask | c.ButtonPressMask | c.ButtonReleaseMask | c.Button1MotionMask;
        c.wWindowMap(managed);
    }

    pub fn hide(dialog: *DialogWindow) void {
        const index = std.mem.findScalar(*DialogWindow, windows.items, dialog) orelse return;
        _ = windows.swapRemove(index);
        c.wUnmanageWindow(dialog.managed, c.False, c.False);
        dialog.managed = null;
        if (dialog.picture) |picture| picture.release();
        dialog.picture = null;
        _ = c.XDestroyWindow(c.dpy, dialog.window);
    }

    /// Until this is true. The window manager keeps working in the meantime, but
    /// other dialogs have to wait.
    pub fn runUntil(dialog: *DialogWindow, done: *const bool) void {
        const before = modal;
        modal = dialog;
        defer modal = before;
        while (!done.*) {
            var event = loop.nextEvent();
            if (!isForOldDialog(&event)) _ = c.WMHandleEvent(&event);
        }
    }

    fn handle(dialog: *DialogWindow, event: ui.Event) void {
        if (modal != null and modal != dialog) return;
        dialog.panel.handle(event);
        const part = dialog.panel.takeDamage() orelse return;
        if (dialog.picture) |picture| picture.update(dialog.panel.image, part);
    }
};

extern fn W_GetViewForXWindow(display: *c.Display, window: c.Window) ?*anyopaque;

/// For the dialogs that are still those of WINGs.
fn isForOldDialog(event: *const c.XEvent) bool {
    return switch (event.type) {
        c.KeyPress, c.KeyRelease, c.ButtonPress, c.ButtonRelease, c.MotionNotify => W_GetViewForXWindow(c.dpy.?, event.xany.window) != null,
        else => false,
    };
}

/// Whether the event was for a dialog. Keys come later, when it is clear that
/// they are no shortcuts.
export fn wDialogHandleEvent(event: *const c.XEvent) c.Bool {
    const translated: ui.Event = switch (event.type) {
        c.ButtonPress => .{ .press = .{ .x = event.xbutton.x, .y = event.xbutton.y } },
        c.ButtonRelease => .{ .release = .{ .x = event.xbutton.x, .y = event.xbutton.y } },
        c.MotionNotify => .{ .motion = .{ .x = event.xmotion.x, .y = event.xmotion.y } },
        else => return c.False,
    };
    for (windows.items) |dialog| if (dialog.window == event.xany.window) {
        if (event.type == c.MotionNotify or event.xbutton.button == c.Button1) dialog.handle(translated);
        return c.True;
    };
    return c.False;
}

/// Whether the window is one of a dialog.
export fn wDialogHandleKey(window: *const c.WWindow, event: *c.XKeyEvent) c.Bool {
    for (windows.items) |dialog| if (dialog.managed == window) {
        var symbol: c.KeySym = c.NoSymbol;
        _ = c.XLookupString(event, null, 0, &symbol, null);
        dialog.handle(.{ .key = switch (symbol) {
            c.XK_Return, c.XK_KP_Enter => .enter,
            c.XK_Escape => .escape,
            else => .other,
        } });
        return c.True;
    };
    return c.False;
}
