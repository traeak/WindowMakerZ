//! When a window goes away, or when we do.

const common = @import("common.zig");
const notifications = @import("notifications.zig");
const windowlist = @import("windowlist.zig");
const c = common.c;
const hasAttribute = common.hasAttribute;
const leaders = @import("leaders.zig");
const appmenu = @import("appmenu.zig");
const arrange = @import("arrange.zig");
const cores = @import("x11/window.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const icons = @import("icon.zig");
const input = @import("x11/input.zig");
const inspector = @import("inspector.zig");
const objects = @import("x11/objects.zig");
const stacking = @import("stacking.zig");
const windowhints = @import("windowhints.zig");
const winmenu = @import("winmenu.zig");
const x11_client = @import("x11/client.zig");
const applications = @import("application.zig");
const framewin = @import("framewin.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const window_zig = @import("window.zig");

const Window = window_zig.Window;

/// What becomes of the window itself.
pub const Fate = enum {
    /// It goes back to the root window.
    restored,
    /// It stays where it is: somebody else has it now, or it is one of our dialogs.
    left_alone,
    /// It does not exist anymore.
    destroyed,
};

pub fn wUnmanageWindow(window: *Window, fate: Fate) void {
    const screen: *screens.Screen = window.screen_ptr;
    const frame = window.frame.?;
    if (window.flags.inspector_open) inspector.wCloseInspectorForWindow(window);
    if (window.flags.menu_open_for_me) winmenu.CloseWindowMenu(screen);
    if (screen.bfs_focused_window == window) screen.bfs_focused_window = null;

    // Of a leader we still want to know when it is destroyed
    if (fate != .destroyed) x11_client.wClientLetGo(window, objects.wApplicationOf(window.client_win) != null);
    cores.wCoreUnmap(frame.core);
    x11_client.wClientUnmap(window);
    focus.wSelectWindow(window, false);
    events.wSendRequests();
    if (fate == .restored) x11_client.wClientRestore(window);

    const half_focused = ownerWithHalfFocus(window);
    const had_focus = window.flags.focused;
    removeFromList(screen, window);
    const next = if (screen.focused_window != null) nextFocus(screen, window) else null;

    if (!window.flags.internal_window) notifications.unmanaged.tell(window);
    if (had_focus) {
        if (half_focused) |owner| if (owner != next and !window.flags.is_gnustep) {
            framewin.wFrameWindowChangeState(owner.frame.?, .unfocused);
        };
        focus.wSetFocusTo(screen, next);
    }

    const old: ?*applications.Application = objects.wApplicationOf(window.main_window);
    const first: ?*const Window = screen.focused_window;
    const current: ?*applications.Application = if (first) |known| objects.wApplicationOf(known.main_window) else null;
    if (old) |application| if (application != current) {
        appmenu.wAppMenuUnmap(application.menu);
        if (preferences.highlight_active_app != 0) applications.wApplicationDeactivate(application);
    };

    windowhints.wNETCleanupFrameExtents(window);
    wWindowDestroy(window);
    events.wSendRequests();
}

/// It has to lose that too.
fn ownerWithHalfFocus(window: *const Window) ?*Window {
    if (window.transient_for == window.screen_ptr.root_win) return null;
    const owner: *Window = window_zig.wWindowFor(window.transient_for) orelse return null;
    if (!owner.flags.semi_focused) return null;
    owner.flags.semi_focused = false;
    return owner;
}

fn removeFromList(screen: *screens.Screen, window: *Window) void {
    if (window.prev) |prev| prev.next = window.next;
    if (window.next) |next| {
        next.prev = window.prev;
    } else {
        screen.focused_window = window.prev;
    }
}

fn nextFocus(screen: *screens.Screen, window: *const Window) ?*Window {
    switch (preferences.focus_mode) {
        preferences.focus.click => {
            const owner: ?*Window = window_zig.wWindowFor(window.transient_for);
            if (owner) |known| if (known.flags.mapped and !hasAttribute(known, "no_focusable")) return known;
            return findFocusable(screen, true) orelse findFocusable(screen, false);
        },
        preferences.focus.sloppy => {
            // Without any window, the root window needs the focus for the shortcuts
            var below: c.Window = undefined;
            if (input.wQueryPointer(screen, &below, null, null, null) == 0) return null;
            const found: ?*Window = window_zig.wWindowFor(below);
            return if (found == window) null else found;
        },
        else => return null,
    }
}

fn findFocusable(screen: *const screens.Screen, in_list: bool) ?*Window {
    var next: ?*Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (hasAttribute(window, "no_focusable") or !(window.flags.mapped or window.flags.shaded)) continue;
        if (!in_list or !hasAttribute(window, "skip_window_list")) return window;
    }
    return null;
}

/// Frees everything that belongs to it.
pub fn wWindowDestroy(window: *Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    if (screen.cmap_window == window) screen.cmap_window = null;
    notifications.window_appearance.remove(window);
    window.flags.destroyed = true;
    for (&screen.shortcutWindows) |*windows| {
        windowlist.remove(windows.*, window);
        if (windowlist.windows(windows.*).len == 0) windowlist.free(windows);
    }
    window_zig.wWindowUnsetMark(window);
    leaders.leave(window);

    common.free(window.normal_hints);
    common.free(window.wm_hints);
    common.free(window.wm_instance);
    common.free(window.wm_class);
    common.free(window.wm_gnustep_attr);
    common.gpa.free(window.cmap_windows);
    objects.wObjectRemove(window.client_win);
    if (window.frame) |frame| framewin.wFrameWindowDestroy(frame);
    if (window.icon) |icon| {
        stacking.RemoveFromStackList(icon.core);
        icons.wIconDestroy(icon);
        if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(screen, c.True);
    }
    if (window.net_icon_image) |image| c.RReleaseImage(image);
    common.release(window);
}
