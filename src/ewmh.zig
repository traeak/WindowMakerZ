//! The names of EWMH, the standard for what programs, pagers and window managers tell each
//! other, and what Window Maker knows of it.

const std = @import("std");
const common = @import("common.zig");
const pagerinfo = @import("pagerinfo.zig");
const properties = @import("x11/properties.zig");
const showdesktop = @import("showdesktop.zig");
const reserved = @import("reserved.zig");
const screens = @import("screen.zig");
const windows = @import("window.zig");
const c = common.c;
const cast = common.cast;

/// In X they have capital letters and _NET_ in front, except for utf8_string.
pub const Name = enum {
    supported,
    client_list,
    client_list_stacking,
    number_of_desktops,
    desktop_geometry,
    desktop_viewport,
    current_desktop,
    desktop_names,
    active_window,
    workarea,
    gtk_workareas,
    gtk_frame_extents,
    supporting_wm_check,
    virtual_roots,
    desktop_layout,
    showing_desktop,

    close_window,
    moveresize_window,
    wm_moveresize,

    wm_name,
    wm_visible_name,
    wm_icon_name,
    wm_visible_icon_name,
    wm_desktop,
    wm_fullscreen_monitors,
    wm_window_type,
    wm_window_type_desktop,
    wm_window_type_dock,
    wm_window_type_toolbar,
    wm_window_type_menu,
    wm_window_type_utility,
    wm_window_type_splash,
    wm_window_type_dialog,
    wm_window_type_dropdown_menu,
    wm_window_type_popup_menu,
    wm_window_type_tooltip,
    wm_window_type_notification,
    wm_window_type_combo,
    wm_window_type_dnd,
    wm_window_type_normal,
    wm_state,
    wm_state_modal,
    wm_state_sticky,
    wm_state_maximized_vert,
    wm_state_maximized_horz,
    wm_state_shaded,
    wm_state_skip_taskbar,
    wm_state_skip_pager,
    wm_state_hidden,
    wm_state_fullscreen,
    wm_state_above,
    wm_state_below,
    wm_state_focused,
    wm_state_demands_attention,
    wm_allowed_actions,
    wm_action_move,
    wm_action_resize,
    wm_action_minimize,
    wm_action_shade,
    wm_action_stick,
    wm_action_maximize_horz,
    wm_action_maximize_vert,
    wm_action_fullscreen,
    wm_action_change_desktop,
    wm_action_close,
    wm_strut,
    wm_strut_partial,
    wm_icon_geometry,
    wm_icon,
    wm_pid,
    wm_handled_icons,
    wm_window_opacity,

    frame_extents,
    request_frame_extents,
    restack_window,

    wm_ping,
    wm_user_time,
    wm_user_time_window,
    startup_id,
    wm_sync_request,
    wm_sync_request_counter,

    utf8_string,
};

const all = std.enums.values(Name);

/// What a program wants with _NET_WM_MOVERESIZE. The first eight are the edge or corner that
/// it wants to move.
pub const moveresize = struct {
    pub const size_topleft: c_int = 0;
    pub const size_top: c_int = 1;
    pub const size_topright: c_int = 2;
    pub const size_right: c_int = 3;
    pub const size_bottomright: c_int = 4;
    pub const size_bottom: c_int = 5;
    pub const size_bottomleft: c_int = 6;
    pub const size_left: c_int = 7;
    pub const move: c_int = 8;
    pub const size_keyboard: c_int = 9;
    pub const move_keyboard: c_int = 10;
    pub const cancel: c_int = 11;
};

const names: [all.len][*:0]const u8 = blk: {
    @setEvalBranchQuota(20000);
    var result: [all.len][*:0]const u8 = undefined;
    for (all, 0..) |name, i| {
        const tag = @tagName(name);
        var buffer: [tag.len]u8 = undefined;
        const upper = std.ascii.upperString(&buffer, tag)[0..tag.len].*;
        const prefix = if (name == .utf8_string) "" else if (std.mem.startsWith(u8, tag, "gtk_")) "_" else "_NET_";
        result[i] = prefix ++ upper ++ "";
    }
    break :blk result;
};

var atoms: [all.len]c.Atom = @splat(c.None);

pub fn atom(name: Name) c.Atom {
    return atoms[@backingInt(name)];
}

/// What we know about a screen beyond the properties.
pub const Data = struct {
    screen: *screens.Screen,
    /// By panels and the like
    areas: std.ArrayList(reserved.Area) = .empty,
    told: reserved.Told = .{},
    /// Those that are hidden to show the desktop, or null if it is not shown
    hidden: ?[]*windows.Window = null,
};

/// Null before start().
pub fn dataOf(screen: *const screens.Screen) ?*Data {
    return screen.netdata;
}

/// All that we make use of. Pagers and toolkits look at it.
const supported = [_]Name{
    .client_list,
    .client_list_stacking,
    .number_of_desktops,
    .desktop_geometry,
    .desktop_viewport,
    .current_desktop,
    .desktop_names,
    .active_window,
    .workarea,
    .gtk_workareas,
    .gtk_frame_extents,
    .supporting_wm_check,
    .showing_desktop,
    .wm_moveresize,
    .moveresize_window,
    .restack_window,
    .request_frame_extents,
    .wm_sync_request,
    .wm_ping,
    .wm_desktop,
} ++ (if (@hasDecl(c, "USE_XINERAMA")) [_]Name{.wm_fullscreen_monitors} else [_]Name{}) ++ [_]Name{
    .wm_window_type,
    .wm_window_type_desktop,
    .wm_window_type_dock,
    .wm_window_type_toolbar,
    .wm_window_type_menu,
    .wm_window_type_utility,
    .wm_window_type_splash,
    .wm_window_type_dialog,
    .wm_window_type_dropdown_menu,
    .wm_window_type_popup_menu,
    .wm_window_type_tooltip,
    .wm_window_type_notification,
    .wm_window_type_combo,
    .wm_window_type_dnd,
    .wm_window_type_normal,

    .wm_state,
    .wm_state_sticky,
    .wm_state_shaded,
    .wm_state_maximized_horz,
    .wm_state_maximized_vert,
    .wm_state_skip_taskbar,
    .wm_state_skip_pager,
    .wm_state_hidden,
    .wm_state_fullscreen,
    .wm_state_above,
    .wm_state_below,
    .wm_state_focused,
    .wm_state_demands_attention,

    .wm_allowed_actions,
    .wm_action_move,
    .wm_action_resize,
    .wm_action_minimize,
    .wm_action_shade,
    .wm_action_stick,
    .wm_action_maximize_horz,
    .wm_action_maximize_vert,
    .wm_action_fullscreen,
    .wm_action_change_desktop,
    .wm_action_close,

    .wm_strut,
    .wm_icon_geometry,
    .wm_icon,
    .wm_handled_icons,
    .wm_user_time,
    .wm_user_time_window,
    .wm_window_opacity,

    .frame_extents,

    .wm_name,
    .wm_icon_name,
};

fn describeUs(screen: *screens.Screen) void {
    var list: List(supported.len) = .{};
    for (supported) |name| list.add(name);
    list.set(screen.root_win, .supported);

    // This window shows that there is a window manager, and which one
    const window = screen.info_window;
    properties.wSetNumber(screen.root_win, atom(.supporting_wm_check), c.XA_WINDOW, @bitCast(window));
    properties.wSetNumber(window, atom(.supporting_wm_check), c.XA_WINDOW, @bitCast(window));
    const name = "WindowMaker " ++ c.VERSION;
    properties.wSetText(window, atom(.wm_name), atom(.utf8_string), name, name.len);
    properties.wSetNumber(window, atom(.wm_pid), c.XA_CARDINAL, std.c.getpid());
    properties.wSetClass(window, "wmaker", "WindowMaker");
}

/// Names for a property.
pub fn List(comptime most: usize) type {
    return struct {
        items: [most]c.Atom = undefined,
        len: usize = 0,

        pub fn add(list: *@This(), name: Name) void {
            list.items[list.len] = atom(name);
            list.len += 1;
        }

        pub fn set(list: *const @This(), window: c.Window, property: Name) void {
            properties.wSetNumbers(window, atom(property), c.XA_ATOM, &list.items, cast(c_int, list.len));
        }
    };
}

pub fn start(screen: *screens.Screen) void {
    properties.wAtoms(@ptrCast(&names), names.len, &atoms);
    const data = common.gpa.create(Data) catch common.oom();
    data.* = .{ .screen = screen };
    screen.netdata = data;

    describeUs(screen);
    pagerinfo.start(data);
    showdesktop.tell(screen, false);
    screens.wScreenUpdateUsableArea(screen);
}

/// The next window manager starts with a clean root window.
pub fn cleanUp(screen: *screens.Screen) void {
    for (atoms) |name| properties.wDeleteProperty(screen.root_win, name);
    reserved.cleanUp(screen);
}
