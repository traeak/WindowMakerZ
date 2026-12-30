//! Windows that become icons, and back.

const std = @import("std");
const common = @import("common.zig");
const focus = @import("focus.zig");
const notifications = @import("notifications.zig");
const placement = @import("placement.zig");
const present = @import("x11/present.zig");
const stacking = @import("stacking.zig");
const zoom = @import("zoom.zig");
const client = @import("client.zig");
const input = @import("x11/input.zig");
const shade = @import("shade.zig");
const x11_client = @import("x11/client.zig");
const arrange = @import("arrange.zig");
const cores = @import("x11/window.zig");
const cursors = @import("x11/cursors.zig");
const events = @import("x11/events.zig");
const global = @import("global.zig");
const icons = @import("icon.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const xinerama = @import("xinerama.zig");
const c = common.c;
const cast = common.cast;
const tr = common.tr;
const hasAttribute = common.hasAttribute;
const Window = windows.Window;

fn changed(window: *Window) void {
    notifications.changed_state.tell(.{ .window = window });
}

fn rectOf(window: *const Window) zoom.Rect {
    const core = window.frame.*.core;
    return .{
        .x = window.frame_x,
        .y = window.frame_y,
        .width = core.*.width,
        .height = core.*.height,
    };
}

/// Where the icon is. Null if there should be no animation.
fn target(window: *const Window) ?zoom.Rect {
    if (!@hasDecl(c, "USE_ANIMATIONS")) return null;
    if (window.screen_ptr.*.flags.startup or preferences.no_animations != 0) return null;
    if (window.flags.skip_next_animation or window.icon == null) return null;

    if (window.flags.net_handle_icon) {
        return .{ .x = window.icon_x, .y = window.icon_y, .width = window.icon_w, .height = window.icon_h };
    }
    if (preferences.disable_miniwindows != 0) {
        return .{ .x = 0, .y = 0, .width = window.screen_ptr.*.scr_width, .height = window.screen_ptr.*.scr_height };
    }
    const core = window.icon.*.core;
    return .{ .x = window.icon_x, .y = window.icon_y, .width = core.*.width, .height = core.*.height };
}

/// We show the icon, not a pager or something like that.
fn hasMiniwindow(window: *const Window) bool {
    return preferences.disable_miniwindows == 0 and !window.flags.net_handle_icon;
}

/// So that nothing is empty during an animation.
pub fn repaint() void {
    var event: events.Event = undefined;
    while (events.wTakeEvent(c.Expose, c.None, &event) != 0) events.wHandleEvent(&event);
    events.wWaitForServer();
}

// Dialogs go with their window

fn isDialogOf(window: *const Window, owner: *const Window) bool {
    return window != owner and window.transient_for == owner.client_win;
}

/// Programs can make circles of them. All of those contain the first window.
fn hideDialogsOf(owner: *Window, first: *const Window) void {
    const screen: *screens.Screen = owner.screen_ptr;
    var next: ?*Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (window == first or !isDialogOf(window, owner)) continue;
        if (!window.flags.mapped and !screen.flags.startup and !window.flags.shaded) continue;
        hideDialogsOf(window, first);
        window.flags.miniaturized = true;
        if (window.flags.shaded) cores.wCoreUnmap(window.frame.*.core) else windowplace.wWindowUnmap(window);
        client.wClientSetState(window, c.IconicState, c.None);
        changed(window);
    }
}

fn showDialogsOf(owner: *Window) void {
    var next: ?*Window = owner.screen_ptr.*.focused_window;
    while (next) |window| : (next = window.prev) {
        if (!isDialogOf(window, owner)) continue;
        if (!window.flags.miniaturized or window.icon != null) continue;
        showDialogsOf(window);
        window.flags.miniaturized = false;
        if (window.flags.shaded) cores.wCoreMap(window.frame.*.core) else windowplace.wWindowMap(window);
        window.flags.semi_focused = false;
        client.wClientSetState(window, c.NormalState, c.None);
        changed(window);
    }
}

fn isDialog(window: *const Window) bool {
    return window.transient_for != c.None and window.transient_for != window.screen_ptr.*.root_win;
}

/// The owner, or its owner if that is a dialog too, and so on.
fn ownerOf(first: ?*Window) ?*Window {
    var next = first orelse return null;
    // Programs can make circles of them
    var left = next.screen_ptr.*.window_count + 1;
    while (next.transient_for != c.None and left > 0) : (left -= 1) {
        next = windows.wWindowFor(next.transient_for) orelse return null;
    }
    if (left != 0) return next;
    common.warning(@src(), tr("window \"%s\" has a severely broken WM_TRANSIENT_FOR hint"), .{next.frame.*.title});
    return null;
}

/// Handles other events at the end. The window may be gone then.
pub fn wIconifyWindow(window: *Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    var place: Place = undefined;
    // The program may have closed it already
    if (x11_client.wGetPlace(window.client_win, &place.x, &place.y, &place.width, &place.height) == 0) return;
    if (window.flags.miniaturized) return;
    if (isDialog(window)) if (windows.wWindowFor(window.transient_for)) |owner| if (owner.flags.miniaturized) return;

    const is_here = window.frame.*.workspace == screen.current_workspace;
    // Creating the icon may take a while
    if (is_here) {
        _ = input.wGrabPointer(screen.root_win, c.False, c.ButtonMotionMask | c.ButtonReleaseMask, cursors.shapes.normal);
    }
    if (hasMiniwindow(window)) createIcon(window, place);
    window.flags.miniaturized = true;
    window.flags.mapped = false;
    hideDialogsOf(window, window);

    if (is_here) {
        input.wUngrabPointer();
        windowplace.wWindowUnmap(window);
        // So that the server knows what has to be painted before the animation
        events.wWaitForServer();
        client.wClientSetState(window, c.IconicState, if (hasMiniwindow(window)) window.icon.*.icon_win else c.None);
        repaint();
        if (target(window)) |to| zoom.animate(screen, rectOf(window), to);
    }
    window.flags.skip_next_animation = false;

    if (hasMiniwindow(window)) {
        const core = window.icon.*.core;
        if (screen.current_workspace == window.frame.*.workspace or common.isOmnipresent(window) or
            preferences.sticky_icons != 0) cores.wCoreMap(core);
        stacking.AddToStackList(core);
        stacking.wLowerFrame(core);
    }
    if (is_here) {
        giveFocusAway(window);
        // Those that came during the animation
        if (@hasDecl(c, "USE_ANIMATIONS") and !screen.flags.startup) {
            events.wHandlePendingEvents();
            if (windows.wWindowIsThere(screen, window) == 0) return;
        }
    }

    // It may not be miniaturized anymore
    if (window.flags.selected and hasMiniwindow(window) and window.icon != null) icons.wIconSelect(window.icon);
    changed(window);
    if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(screen, c.True);
}

/// Of a window of the program inside of the frame.
const Place = struct { x: c_int, y: c_int, width: c_uint, height: c_uint };

fn createIcon(window: *Window, place: Place) void {
    const screen: *screens.Screen = window.screen_ptr;
    if (!window.flags.icon_moved) {
        placement.PlaceIcon(screen, &window.icon_x, &window.icon_y, xinerama.wGetHeadForWindow(window));
    }
    window.icon = icons.icon_create_for_wwindow(window);
    window.icon.*.mapped = true;
    // Always, as the setting for it can change while there is an icon
    if (window.client_win == c.None or !window.flags.mapped) return;

    cores.wCoreRaise(window.frame.*.core);
    var x: c_int = undefined;
    var y: c_int = undefined;
    x11_client.wClientOrigin(window, &x, &y);
    const width = onScreen(x -% place.x, place.width, screen.scr_width);
    const height = onScreen(y -% place.y, place.height, screen.scr_height);
    if (@as(?*c.RImage, present.wGrabArea(screen, window.client_win, 0, 0, width, height))) |preview| {
        icons.set_icon_minipreview(window.icon, preview);
        c.RReleaseImage(preview);
        return;
    }
    var buffer: [32]u8 = undefined;
    const title: [*c]const u8 = window.frame.*.title orelse
        (std.fmt.bufPrintSentinel(&buffer, "(id=0x{x})", .{window.client_win}, 0) catch unreachable).ptr;
    common.warning(@src(), tr("creation of mini-preview failed for window \"%s\""), .{title});
}

fn onScreen(place: c_int, size: c_uint, end: c_int) c_int {
    const length: c_int = @bitCast(size);
    return if (place +% length > end) end -% place else length;
}

/// To the next one that is visible, or to none if the focus follows the mouse.
fn giveFocusAway(window: *Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    const owner = ownerOf(screen.focused_window);
    if (preferences.focus_mode != preferences.focus.click) return focus.wSetFocusTo(screen, null);
    if (!window.flags.focused and (owner == null or owner.?.client_win != window.client_win)) return;

    var next: ?*Window = window.prev;
    while (next) |other| : (next = other.prev) {
        if (hasAttribute(other, "no_focusable") or other.flags.hidden or other.flags.miniaturized) continue;
        if (other.frame.*.workspace == window.frame.*.workspace) break;
    }
    focus.wSetFocusTo(screen, next);
}

/// It appears on the current workspace. Handles other events, and the window may be gone after
/// that.
pub fn wDeiconifyWindow(window: *Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    global.ignore_workspace_change = c.True;
    defer global.ignore_workspace_change = c.False;

    // It was hidden to show the desktop of another workspace
    const stays_there = window.flags.net_show_desktop and window.frame.*.workspace != screen.current_workspace;
    if (!stays_there) windowplace.wWindowChangeWorkspace(window, screen.current_workspace);
    if (!window.flags.miniaturized) return;

    if (isDialog(window)) if (ownerOf(window)) |owner| if (owner.flags.miniaturized) {
        wDeiconifyWindow(owner);
        if (windows.wWindowIsThere(screen, window) == 0) return;
        focus.wSetFocusTo(screen, window);
        stacking.wRaiseFrame(window.frame.*.core);
        return;
    };

    window.flags.miniaturized = false;
    if (!stays_there and !window.flags.shaded) window.flags.mapped = true;
    if ((!stays_there or preferences.sticky_icons != 0) and hasMiniwindow(window) and window.icon != null) {
        if (window.icon.*.selected) icons.wIconSelect(window.icon);
        cores.wCoreUnmap(window.icon.*.core);
    }
    // Its monitor may be gone
    windowplace.wWindowSnapToHead(window);

    if (!stays_there) {
        if (target(window)) |from| zoom.animate(screen, from, rectOf(window));
        window.flags.skip_next_animation = false;
        input.wGrabServer();
        const core = window.frame.*.core;
        if (!window.flags.shaded) x11_client.wClientMap(window);
        cores.wCoreMap(core);
        stacking.wRaiseFrame(core);
        if (!window.flags.shaded) client.wClientSetState(window, c.NormalState, c.None);
        showDialogsOf(window);
    }
    if (hasMiniwindow(window) and window.icon != null) {
        stacking.RemoveFromStackList(window.icon.*.core);
        focus.wSetFocusTo(screen, window);
        icons.wIconDestroy(window.icon);
        window.icon = null;
    }
    if (!stays_there) {
        input.wUngrabServer();
        focus.wSetFocusTo(screen, window);
        // Those that came during the animation
        if (@hasDecl(c, "USE_ANIMATIONS") and !screen.flags.startup) {
            events.wHandlePendingEvents();
            if (windows.wWindowIsThere(screen, window) == 0) return;
        }
    }

    if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(screen, c.True);
    changed(window);
    // It may have been shaded before
    if (!stays_there) shade.wUnshadeWindow(window);
}
