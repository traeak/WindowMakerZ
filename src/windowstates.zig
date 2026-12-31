//! The states of a window, like shaded or on all workspaces: tells other programs about them,
//! and changes them if they ask for it. Also what one may do with a window.

const common = @import("common.zig");
const attention = @import("attention.zig");
const Directions = @import("directions.zig").Directions;
const ewmh = @import("ewmh.zig");
const fullscreen = @import("fullscreen.zig");
const maximize_zig = @import("maximize.zig");
const miniaturize = @import("miniaturize.zig");
const preferences = @import("preferences.zig");
const properties = @import("x11/properties.zig");
const screens = @import("screen.zig");
const shade = @import("shade.zig");
const stacking = @import("stacking.zig");
const switchmenu = @import("switchmenu.zig");
const windows = @import("window.zig");
const workspacesets = @import("workspacesets.zig");
const windowtypes = @import("windowtypes.zig");
const c = common.c;
const atom = ewmh.atom;
const hasAttribute = common.hasAttribute;
const isOmnipresent = common.isOmnipresent;

pub fn tellWorkspace(window: *windows.Window) void {
    setWorkspace(window, if (isOmnipresent(window)) -1 else window.frame.?.workspace);
}

fn setWorkspace(window: *windows.Window, number: c_long) void {
    properties.wSetNumber(window.client_win, atom(.wm_desktop), c.XA_CARDINAL, number);
}

/// The workspace too if that may have changed.
pub fn tell(window: *windows.Window, moved: bool) void {
    const flags = &window.flags;
    const is_everywhere = isOmnipresent(window);
    const has_sticky_icon = preferences.sticky_icons;
    if (moved or (has_sticky_icon and !is_everywhere)) tellWorkspace(window);

    var states: ewmh.List(15) = .{};
    if (is_everywhere) states.add(.wm_state_sticky);
    if (flags.shaded) states.add(.wm_state_shaded);
    if (flags.maximized.horizontal) states.add(.wm_state_maximized_horz);
    if (flags.maximized.vertical) states.add(.wm_state_maximized_vert);
    if (hasAttribute(window, "skip_window_list")) states.add(.wm_state_skip_taskbar);
    if (flags.net_skip_pager) states.add(.wm_state_skip_pager);
    if ((flags.hidden or flags.miniaturized) and !flags.net_show_desktop) {
        states.add(.wm_state_hidden);
        states.add(.wm_state_skip_pager);
        if (flags.miniaturized and has_sticky_icon) {
            if (!is_everywhere) setWorkspace(window, -1);
            states.add(.wm_state_sticky);
        }
    }
    if (hasAttribute(window, "sunken")) states.add(.wm_state_below);
    if (hasAttribute(window, "floating")) states.add(.wm_state_above);
    if (flags.fullscreen) states.add(.wm_state_fullscreen);
    if (flags.focused) states.add(.wm_state_focused);
    if (flags.demands_attention) states.add(.wm_state_demands_attention);
    states.set(window.client_win, .wm_state);

    if (@hasDecl(c, "USE_XINERAMA") and flags.fullscreen and flags.fullscreen_monitors[0] != -1) {
        properties.wSetNumbers(window.client_win, atom(.wm_fullscreen_monitors), c.XA_CARDINAL, &flags.fullscreen_monitors, 4);
    }
}

/// The window does not belong to us anymore.
pub fn forget(window: *windows.Window) void {
    properties.wDeleteProperty(window.client_win, atom(.wm_desktop));
    properties.wDeleteProperty(window.client_win, atom(.wm_state));
    if (@hasDecl(c, "USE_XINERAMA")) properties.wDeleteProperty(window.client_win, atom(.wm_fullscreen_monitors));
    properties.wDeleteProperty(window.client_win, atom(.wm_allowed_actions));
}

pub fn tellActions(window: *windows.Window) void {
    const is_resizable = common.isResizable(window);
    var actions: ewmh.List(10) = .{};
    if (!hasAttribute(window, "no_movable") and !window.flags.fullscreen) actions.add(.wm_action_move);
    if (is_resizable) actions.add(.wm_action_resize);
    if (!hasAttribute(window, "no_miniaturizable")) actions.add(.wm_action_minimize);
    if (!hasAttribute(window, "no_shadeable")) actions.add(.wm_action_shade);
    actions.add(.wm_action_stick);
    if (is_resizable) {
        actions.add(.wm_action_maximize_horz);
        actions.add(.wm_action_maximize_vert);
    }
    actions.add(.wm_action_fullscreen);
    actions.add(.wm_action_change_desktop);
    if (!hasAttribute(window, "no_closable")) actions.add(.wm_action_close);
    actions.set(window.client_win, .wm_allowed_actions);
}

/// Before the window is shown for the first time, so this only notes it.
pub fn startWith(window: *windows.Window, state: c.Atom) void {
    const flags = &window.flags;
    if (state == atom(.wm_state_sticky)) {
        if (!flags.omnipresent) windows.wWindowSetOmnipresent(window, true);
    } else if (state == atom(.wm_state_shaded)) {
        flags.shaded = true;
    } else if (state == atom(.wm_state_skip_taskbar)) {
        window.client_flags.skip_window_list = true;
    } else if (state == atom(.wm_state_skip_pager)) {
        flags.net_skip_pager = true;
    } else if (state == atom(.wm_state_maximized_vert)) {
        flags.maximized.vertical = true;
    } else if (state == atom(.wm_state_maximized_horz)) {
        flags.maximized.horizontal = true;
    } else if (state == atom(.wm_state_hidden)) {
        flags.miniaturized = true;
    } else if (state == atom(.wm_state_fullscreen)) {
        flags.fullscreen = true;
    } else if (state == atom(.wm_state_above)) {
        window.client_flags.floating = true;
    } else if (state == atom(.wm_state_below)) {
        window.client_flags.sunken = true;
    } else if (state == atom(.wm_state_demands_attention)) {
        flags.demands_attention = true;
    }
}

/// A program or a pager asks for a change of up to two states.
///
/// Shading and miniaturizing handle other events, so the window can be gone afterwards.
pub fn request(window: *windows.Window, action: c_int, first: c.Atom, second: c.Atom) void {
    const screen: *screens.Screen = window.screen_ptr;
    const maximized = window.flags.maximized;
    for ([_]c.Atom{ first, second }, 0..) |state, i| {
        if (i > 0 and state == c.None) break;
        change(window, state, action);
        if (!windows.wWindowIsThere(screen, window)) return;
    }

    const now = window.flags.maximized;
    if (!now.is(maximized)) {
        if (!now.any()) {
            window.flags.maximized = maximized;
            maximize_zig.wUnmaximizeWindow(window);
        } else maximize_zig.wMaximizeWindow(window, now, workspacesets.headOf(window));
    }
    tell(window, false);
}

const toggle = 2;

/// 0 removes the state, and any other number adds it.
fn change(window: *windows.Window, state: c.Atom, action: c_int) void {
    const flags = &window.flags;
    if (state == atom(.wm_state_sticky)) {
        windows.wWindowSetOmnipresent(window, wants(action, isOmnipresent(window)));
    } else if (state == atom(.wm_state_shaded)) {
        if (wants(action, flags.shaded)) shade.wShadeWindow(window) else shade.wUnshadeWindow(window);
    } else if (state == atom(.wm_state_skip_taskbar)) {
        const was_skipped = hasAttribute(window, "skip_window_list");
        window.client_flags.skip_window_list = wants(action, window.client_flags.skip_window_list);
        // The user may want something else
        if (hasAttribute(window, "skip_window_list") != was_skipped) {
            switchmenu.UpdateSwitchMenu(window.screen_ptr, window, if (was_skipped) switchmenu.news.added else switchmenu.news.removed);
        }
    } else if (state == atom(.wm_state_skip_pager)) {
        flags.net_skip_pager = wants(action, flags.net_skip_pager);
    } else if (state == atom(.wm_state_maximized_vert)) {
        maximize(window, .{ .vertical = true }, action);
    } else if (state == atom(.wm_state_maximized_horz)) {
        maximize(window, .{ .horizontal = true }, action);
    } else if (state == atom(.wm_state_hidden)) {
        if (wants(action, flags.miniaturized)) miniaturize.wIconifyWindow(window) else miniaturize.wDeiconifyWindow(window);
    } else if (state == atom(.wm_state_fullscreen)) {
        if (wants(action, flags.fullscreen)) return fullscreen.enter(window);
        fullscreen.leave(window);
        flags.fullscreen_monitors[0] = -1;
    } else if (state == atom(.wm_state_above)) {
        window.client_flags.floating = wants(action, window.client_flags.floating);
        stacking.ChangeStackingLevel(window.frame.?.core, windowtypes.levelOf(window));
    } else if (state == atom(.wm_state_below)) {
        window.client_flags.sunken = wants(action, window.client_flags.sunken);
        stacking.ChangeStackingLevel(window.frame.?.core, windowtypes.levelOf(window));
    } else if (state == atom(.wm_state_demands_attention)) {
        if (wants(action, flags.demands_attention)) attention.want(window) else attention.forget(window);
    }
}

fn wants(action: c_int, now: bool) bool {
    return if (action == toggle) !now else action != 0;
}

fn maximize(window: *windows.Window, direction: Directions, action: c_int) void {
    const now = window.flags.maximized;
    const wanted = if (wants(action, now.hasAll(direction))) now.with(direction) else now.without(direction);
    maximize_zig.wMaximizeWindow(window, wanted, workspacesets.headOf(window));
}
