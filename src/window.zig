//! The windows that we manage: finding them, and what does not fit elsewhere.

const std = @import("std");
const common = @import("common.zig");
const cursors = @import("x11/cursors.zig");
const events = @import("x11/events.zig");
const input = @import("x11/input.zig");
const keybindings = @import("keybindings.zig");
const notifications = @import("notifications.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const rootmenu = @import("rootmenu.zig");
const switchmenu = @import("switchmenu.zig");
const c = common.c;
const hasAttribute = common.hasAttribute;
const isOmnipresent = common.isOmnipresent;
const windowclicks = @import("windowclicks.zig");

const Window = c.WWindow;

/// The one with this window of a program, or with this frame.
pub fn wWindowFor(id: c.Window) ?*Window {
    if (id == c.None) return null;
    const object: *const c.WObjDescriptor = objects.wObjectOf(id) orelse return null;
    switch (object.parent_type) {
        c.WCLASS_WINDOW => return @ptrCast(@alignCast(object.parent)),
        c.WCLASS_FRAME => {
            const frame: *const c.WFrameWindow = @ptrCast(@alignCast(object.parent));
            return if (frame.flags.is_client_window_frame) @ptrCast(@alignCast(frame.child)) else null;
        },
        else => return null,
    }
}

/// Without anything. wWindowDestroy() frees it.
pub fn wWindowCreate() *Window {
    const window: *Window = common.create(Window);
    common.retain(window);
    const object = &window.client_descriptor;
    object.handle_mousedown = windowclicks.pressed;
    object.parent = window;
    object.self = window;
    object.parent_type = c.WCLASS_WINDOW;
    return window;
}

/// The last one of the list. It had the focus longest ago, or never.
pub fn addToList(screen: *c.WScreen, window: *Window) void {
    window.next = null;
    window.prev = null;
    const first: *Window = screen.focused_window orelse {
        screen.focused_window = window;
        return;
    };
    const last = lastFrom(first);
    last.prev = window;
    window.next = last;
}

pub fn lastFrom(window: *Window) *Window {
    var last = window;
    while (last.prev != null) last = last.prev;
    return last;
}

/// Whether it is still among the windows of the screen. What handles other events may lose it.
pub fn wWindowIsThere(screen: *const c.WScreen, wanted: ?*const Window) c.Bool {
    var next: ?*const Window = screen.focused_window;
    while (next) |window| : (next = window.prev) if (window == wanted) return c.True;
    return c.False;
}

/// Another window hides it completely.
pub fn wWindowIsFullyCovered(window: *const Window) c.Bool {
    const screen: *const c.WScreen = window.screen_ptr;
    const rect: Rect = .of(window);
    var next: ?*const Window = screen.focused_window;
    while (next) |other| : (next = other.prev) {
        if (other == window or !other.flags.mapped or other.frame == null) continue;
        if (other.frame.*.workspace != screen.current_workspace) continue;
        const cover: Rect = .of(other);
        if (cover.x1 <= rect.x1 and cover.y1 <= rect.y1 and cover.x2 >= rect.x2 and cover.y2 >= rect.y2) return c.True;
    }
    return c.False;
}

/// They touch each other and can be seen together.
pub fn wWindowObscuresWindow(window: *const Window, other: *const Window) c.Bool {
    if (!isOmnipresent(window) and !isOmnipresent(other) and window.frame.*.workspace != other.frame.*.workspace) return c.False;
    const a: Rect = .of(window);
    const b: Rect = .of(other);
    return @intFromBool(a.x2 >= b.x1 and a.y2 >= b.y1 and a.x1 <= b.x2 and a.y1 <= b.y2);
}

const Rect = struct {
    x1: i64,
    y1: i64,
    x2: i64,
    y2: i64,

    fn of(window: *const Window) Rect {
        const core: *const c.WCoreWindow = window.frame.*.core;
        const x: i64 = window.frame_x;
        const y: i64 = window.frame_y;
        return .{ .x1 = x, .y1 = y, .x2 = x + core.width, .y2 = y + core.height };
    }
};

pub fn wWindowSetOmnipresent(window: *Window, wanted: c.Bool) void {
    if (window.flags.omnipresent == (wanted != 0)) return;
    window.flags.omnipresent = wanted != 0;
    notifications.changed_state.tell(.{ .window = window, .is_omnipresent = true });
}

/// The user can find it with this key.
pub fn wWindowSetMark(window: *Window, label: [*:0]const u8) void {
    wWindowUnsetMark(window);
    window.mark_key_label = common.copyText(label);
    switchmenu.UpdateSwitchMenu(window.screen_ptr, window, switchmenu.news.renamed);
}

pub fn wWindowUnsetMark(window: *Window) void {
    if (window.mark_key_label == null) return;
    common.free(window.mark_key_label);
    window.mark_key_label = null;
    switchmenu.UpdateSwitchMenu(window.screen_ptr, window, switchmenu.news.renamed);
}

// Which keys and clicks we get and not the program

pub fn wWindowSetKeyGrabs(window: *const Window) void {
    const frame = window.frame.*.core.*.window;
    for (&keybindings.bindings, 0..) |key, i| {
        // The last one is only for the middle of a sequence
        if (key.keycode == 0 or i == keybindings.keychain_cancel) continue;
        input.wGrabKey(frame, key.keycode, key.modifier);
    }
    rootmenu.wRootMenuBindShortcuts(frame);
}

/// Depends on the focus.
pub fn wWindowResetMouseGrabs(window: *const Window) void {
    const client = window.client_win;
    input.wUngrabButtons(client);
    if (!hasAttribute(window, "no_bind_mouse")) {
        const modifier = preferences.modifier_mask;
        grab(client, c.AnyButton, modifier);
        if (preferences.resize_increment > 0) {
            // Only the wheel: many programs use Control with the other buttons
            for ([_]c_uint{ c.ControlMask, modifier | c.ControlMask }) |modifiers| {
                grab(client, c.Button4, modifiers);
                grab(client, c.Button5, modifiers);
            }
        }
    }
    // Any click gives it the focus
    if (!window.flags.focused and !hasAttribute(window, "no_focusable") and !window.flags.is_gnustep) {
        grab(client, c.AnyButton, c.AnyModifier);
    }
    events.wSendRequests();
}

fn grab(window: c.Window, button: c_uint, modifiers: c_uint) void {
    input.wGrabButton(window, button, modifiers, c.ButtonPressMask | c.ButtonReleaseMask, cursors.shapes.normal);
}
