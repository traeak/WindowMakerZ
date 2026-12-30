//! Which window gets the keyboard.

const common = @import("common.zig");
const windowlist = @import("windowlist.zig");
const heads = @import("heads.zig");
const hide = @import("hide.zig");
const miniaturize = @import("miniaturize.zig");
const colormap = @import("x11/colormap.zig");
const usermenu = @import("usermenu.zig");
const appmenu = @import("appmenu.zig");
const cores = @import("x11/window.zig");
const events = @import("x11/events.zig");
const input = @import("x11/input.zig");
const shade = @import("shade.zig");
const stacking = @import("stacking.zig");
const x11_client = @import("x11/client.zig");
const applications = @import("application.zig");
const framewin = @import("framewin.zig");
const global = @import("global.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windowfocus = @import("windowfocus.zig");
const windowlevels = @import("windowlevels.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const c = common.c;
const cast = common.cast;
const hasAttribute = common.hasAttribute;

/// The screen that had the focus the last time.
var last_screen: ?*screens.Screen = null;

/// Time stamps begin at zero again after seven weeks.
fn isLater(time: c.Time, other: c.Time) bool {
    return time != other and time -% other < 60000;
}

fn deactivate(application: *applications.Application) void {
    appmenu.wAppMenuUnmap(application.menu);
    if (preferences.highlight_active_app != 0) applications.wApplicationDeactivate(application);
}

/// The window becomes the head of the list of windows. Without one nothing has the focus.
pub fn wSetFocusTo(screen: *screens.Screen, wanted: ?*windows.Window) void {
    const time = global.timestamp.last_event;
    const head: ?*windows.Window = screen.focused_window;
    if (screen.flags.ignore_focus_events or isLater(global.timestamp.focus_change, time)) return;

    const old_screen = last_screen orelse screen;
    last_screen = old_screen;
    const before: ?*windows.Window = old_screen.focused_window;
    global.timestamp.focus_change = time;
    const old_application: ?*applications.Application = if (before) |old| objects.wApplicationOf(old.main_window) else null;

    const window = wanted orelse {
        input.wFocusNothing(screen);
        if (before) |old| windowfocus.wWindowUnfocus(old);
        if (old_application) |old| deactivate(old);
        return;
    };

    if (old_screen != screen) if (before) |old| windowfocus.wWindowUnfocus(old);

    const had_focus = window.flags.focused;
    const application: ?*applications.Application = objects.wApplicationOf(window.main_window);
    if (application) |known| known.last_workspace = window.frame.*.workspace;

    const is_focusable = !hasAttribute(window, "no_focusable");
    if (window.flags.mapped and is_focusable) give(screen, window, time) else input.wFocusNothing(screen);
    if (!is_focusable) return;

    if (head != window) {
        moveToHead(screen, window, head);
        if (old_application) |old| if (old != application) deactivate(old);
        // It may have been lowered when it lost the focus
        if (window.flags.fullscreen) stacking.ChangeStackingLevel(window.frame.*.core, windowlevels.fullscreen);
    }
    windowfocus.wWindowFocus(window, head);

    if (application) |known| {
        if (!had_focus) {
            if (@hasDecl(c, "USER_MENU")) usermenu.wUserMenuRefreshInstances(known.menu, window);
            // Only with the mouse, not with Alt+Tab
            if (window.flags.mapped) appmenu.wAppMenuMap(known.menu, window);
        }
        if (preferences.highlight_active_app != 0) applications.wApplicationActivate(known);
    }
    events.wSendRequests();
    last_screen = screen;
}

fn give(screen: *screens.Screen, window: *windows.Window, time: c.Time) void {
    if (preferences.colormap_mode == preferences.colormaps.click) colormap.wColormapInstallForWindow(screen, window);
    switch (window.focus_mode) {
        .no_input => input.wFocusNothing(screen),
        .passive, .locally_active => input.wFocusClient(window),
        // It takes the focus itself
        else => {},
    }
    events.wSendRequests();
    if (window.protocols.TAKE_FOCUS) x11_client.wClientSendProtocol(window, global.atom.wm.take_focus, time);
    events.wWaitForServer();
}

fn moveToHead(screen: *screens.Screen, window: *windows.Window, head: ?*windows.Window) void {
    if (window.prev != null) window.prev.*.next = window.next;
    if (window.next != null) window.next.*.prev = window.prev;
    window.prev = head;
    head.?.next = window;
    window.next = null;
    screen.focused_window = window;
}

const Point = struct { x: c_long, y: c_long };

fn middleOf(window: *const windows.Window) Point {
    const core = window.frame.*.core;
    return .{
        .x = @as(c_long, window.frame_x) + @divTrunc(core.*.width, 2),
        .y = @as(c_long, window.frame_y) + @divTrunc(core.*.height, 2),
    };
}

/// To the nearest window on that side, if there is one.
pub fn toDirection(screen: *screens.Screen, direction: heads.Direction) void {
    const focused: *windows.Window = screen.focused_window orelse return;
    if (!focused.flags.mapped) return;
    const start = middleOf(focused);

    var best: ?*windows.Window = null;
    var least: c_long = undefined;
    // The one that had the focus last comes first
    var next: ?*windows.Window = focused.prev;
    while (next) |window| : (next = window.prev) {
        if (!window.flags.mapped or hasAttribute(window, "no_focusable")) continue;
        if (window.frame == null or window.frame.*.workspace != screen.current_workspace) continue;
        // One cannot see it, and it will not be raised
        if (preferences.circ_raise == 0 and windows.wWindowIsFullyCovered(window) != 0) continue;

        const middle = middleOf(window);
        const x = middle.x - start.x;
        const y = middle.y - start.y;
        const distance, const aside = switch (direction) {
            .right => .{ x, y },
            .left => .{ -x, y },
            .down => .{ y, x },
            .up => .{ -y, x },
        };
        if (distance <= 0) continue;
        const offset = cast(c_long, @abs(aside));
        // Those that are more on another side only if there is nothing else
        const score = distance + offset + @as(c_long, if (offset > distance) 1_000_000 else 0);
        if (best == null or score < least) {
            best = window;
            least = score;
        }
    }
    const window = best orelse return;
    if (preferences.circ_raise != 0) stacking.wRaiseFrame(window.frame.*.core);
    wSetFocusTo(screen, window);
}

/// Goes to its workspace if necessary. Returns whether the window is still there, as other
/// events may be handled meanwhile.
pub fn wMakeWindowVisible(window: *windows.Window) c.Bool {
    const screen: *screens.Screen = window.screen_ptr;
    if (window.frame.*.workspace != screen.current_workspace) {
        workspaces.wWorkspaceChange(screen, window.frame.*.workspace);
        if (windows.wWindowIsThere(screen, window) == 0) return c.False;
    }
    if (window.flags.shaded) shade.wUnshadeWindow(window);

    if (window.flags.hidden) {
        if (objects.wApplicationOf(window.main_window)) |application| {
            // So that this one gets the focus
            application.last_focused = window;
            hide.wUnhideApplication(application, c.False, c.False);
        } else if (window.flags.miniaturized) {
            window.flags.hidden = false;
        } else hide.showWindow(window);
    }
    if (window.flags.miniaturized) {
        miniaturize.wDeiconifyWindow(window);
        return windows.wWindowIsThere(screen, window);
    }
    if (!hasAttribute(window, "no_focusable")) wSetFocusTo(screen, window);
    stacking.wRaiseFrame(window.frame.*.core);
    return c.True;
}

/// If the setting for that is on.
pub fn movePointerTo(window: *windows.Window) void {
    if (preferences.pointer_with_half_max_windows == 0) return;
    x11_client.wClientListen(window);
    input.wWarpPointer(
        window.screen_ptr,
        window.frame_x + cast(c_int, window.client.width / 2),
        window.frame_y + cast(c_int, window.client.height / 2),
    );
    events.wSendRequests();
}

/// Several windows can be selected, to move them together.
pub fn wSelectWindow(window: *windows.Window, flag: c.Bool) void {
    const screen: *screens.Screen = window.screen_ptr;
    const is_selected = flag != 0;
    window.flags.selected = is_selected;
    framewin.wFrameWindowShowBorder(window.frame, @intFromBool(is_selected));
    if (!common.hasBorder(window)) {
        cores.wCoreSetBorderWidth(window.frame.*.core, if (is_selected) @bitCast(screen.frame_border_width) else 0);
    }
    if (is_selected) {
        windowlist.add(&screen.selected_windows, window);
    } else windowlist.remove(screen.selected_windows, window);
}
