//! What changes for the windows when one gets the focus. See focus.zig, which gives it.

const common = @import("common.zig");
const attention = @import("attention.zig");
const focus = @import("focus.zig");
const framepaint = @import("framepaint.zig");
const framewin = @import("framewin.zig");
const keyboard = @import("x11/keyboard.zig");
const notifications = @import("notifications.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windowplace = @import("windowplace.zig");
const c = common.c;
const windows = @import("window.zig");
const winmenu = @import("winmenu.zig");

const Window = windows.Window;

/// The user has chosen it from a list.
pub fn wWindowSingleFocus(maybe: ?*Window) void {
    const window = maybe orelse return;
    if (!focus.wMakeWindowVisible(window)) return;
    const core = window.frame.?.core;
    var x = window.frame_x;
    var y = window.frame_y;
    if (screens.wScreenBringInside(window.screen_ptr, &x, &y, core.width, core.height)) {
        windowplace.wWindowConfigure(window, x, y, @bitCast(window.client.width), @bitCast(window.client.height));
    }
}

/// The one that had it longest ago.
pub fn wWindowFocusPrev(maybe: ?*Window, same_workspace: bool) void {
    const window = maybe orelse return;
    if (window.prev == null) return;
    var next: ?*Window = windows.lastFrom(window);
    if (same_workspace) {
        while (next) |other| : (next = other.next) if (other.frame.?.workspace == window.frame.?.workspace) break;
    }
    wWindowSingleFocus(next);
}

/// The one that had it before.
pub fn wWindowFocusNext(maybe: ?*Window, same_workspace: bool) void {
    const window = maybe orelse return;
    var next: ?*Window = window.prev;
    if (same_workspace) {
        while (next) |other| : (next = other.prev) if (other.frame.?.workspace == window.frame.?.workspace) break;
    }
    wWindowSingleFocus(next);
}

/// It has the focus now, and `before` has lost it. The owner of a dialog keeps half of it.
pub fn wWindowFocus(window: *Window, before: ?*Window) void {
    if (@hasDecl(c, "KEEP_XKB_LOCK_STATUS")) {
        if (preferences.modelock) keyboard.wUseLanguage(window.frame.?.languagemode);
    }
    window.flags.semi_focused = false;
    show(window, .focused);
    window.flags.focused = true;
    attention.forget(window);
    windows.wWindowResetMouseGrabs(window);
    notifications.changed_focus.tell(window);

    const old = before orelse return;
    if (old == window) return;
    const owner: ?*Window = windows.wWindowFor(window.transient_for);
    if (owner == old) {
        old.flags.semi_focused = true;
        return wWindowUnfocus(old);
    }
    const old_owner: ?*Window = windows.wWindowFor(old.transient_for);
    const known = owner orelse return wWindowUnfocus(old);
    if (old_owner == window) return wWindowUnfocus(old);
    if (old_owner == known) {
        // It would lose its half with the other dialog
        known.flags.semi_focused = false;
        wWindowUnfocus(old);
        known.flags.semi_focused = true;
        return;
    }
    known.flags.semi_focused = true;
    wWindowUnfocus(known);
    wWindowUnfocus(old);
}

pub fn wWindowUnfocus(window: *Window) void {
    winmenu.CloseWindowMenu(window.screen_ptr);
    show(window, if (window.flags.semi_focused) .semi_focused else .unfocused);

    if (window.transient_for != c.None and window.transient_for != window.screen_ptr.root_win) {
        const owner: ?*Window = windows.wWindowFor(window.transient_for);
        if (owner) |known| if (known.flags.semi_focused) {
            known.flags.semi_focused = false;
            if (known.flags.mapped or known.flags.shaded) {
                wWindowUnfocus(known);
                framepaint.wFrameWindowPaint(known.frame.?);
            }
        };
    }
    window.flags.focused = false;
    windows.wWindowResetMouseGrabs(window);
    notifications.changed_focus.tell(window);
}

/// Programs with GNUstep paint their title bars themselves.
fn show(window: *Window, look: framewin.Look) void {
    if (!window.flags.is_gnustep) framewin.wFrameWindowChangeState(window.frame.?, look);
}
