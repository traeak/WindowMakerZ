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
const screens = @import("screen.zig");
const switchmenu = @import("switchmenu.zig");
const c = common.c;
const hasAttribute = common.hasAttribute;
const isOmnipresent = common.isOmnipresent;
const windowclicks = @import("windowclicks.zig");
const attributes = @import("attributes.zig");
const cores = @import("x11/window.zig");
const framewin = @import("framewin.zig");
const gnustep = @import("gnustep.zig");
const icons = @import("icon.zig");
const inspector_zig = @import("inspector.zig");
const leaders = @import("leaders.zig");
const properties = @import("x11/properties.zig");

/// How a client gets the keyboard, see ICCCM.
pub const FocusMode = enum(c_uint) { passive, no_input, locally_active, globally_active };

/// A window of a client, or one of our dialogs.
pub const Window = extern struct {
    /// The list by focus: prev had it before.
    prev: [*c]Window,
    next: [*c]Window,
    /// See retain() in common.zig.
    references: c_int,
    screen_ptr: [*c]screens.Screen,
    /// What the user has set.
    user_flags: attributes.Attributes,
    /// Which of them.
    defined_user_flags: attributes.Attributes,
    /// What the client wants, or the defaults.
    client_flags: attributes.Attributes,
    /// If it is open.
    inspector: ?*inspector_zig.Inspector,
    frame: [*c]framewin.Frame,
    /// On the screen.
    frame_x: c_int,
    frame_y: c_int,
    /// Before it was maximized or the like.
    old_geometry: Place,
    /// Before it became fullscreen.
    bfs_geometry: Place,
    maximus_x: c_int,
    maximus_y: c_int,
    /// What the client had.
    old_border_width: c_short,
    client_win: c.Window,
    client_descriptor: objects.Object,
    /// Relative to the root window.
    client: Place,
    normal_hints: [*c]c.XSizeHints,
    /// Can be null.
    wm_hints: [*c]c.XWMHints,
    wm_instance: [*c]u8,
    wm_class: [*c]u8,
    /// Null for other programs.
    wm_gnustep_attr: [*c]gnustep.Attributes,
    /// Of ICCCM.
    state: c_int,
    transient_for: c.Window,
    /// So that several programs have one icon.
    fake_group: [*c]leaders.Group,
    group_id: c.Window,
    client_leader: c.Window,
    /// Of the application.
    main_window: c.Window,
    /// The one that it had before it got a shared icon.
    orig_main_window: c.Window,
    cmap_window_no: c_int,
    cmap_windows: [*c]c.Window,
    /// For _NET_WM_MOVERESIZE.
    moveresize: MoveResize,
    /// What the client understands.
    protocols: properties.Protocols,
    focus_mode: FocusMode,
    /// What we have asked for.
    event_mask: c_long,
    flags: Flags,
    /// Null if it is not miniaturized.
    icon: [*c]icons.Icon,
    icon_x: c_int,
    icon_y: c_int,
    icon_w: c_int,
    icon_h: c_int,
    /// What the client provides.
    net_icon_image: [*c]c.RImage,
    type: c.Atom,
    /// See marks.zig.
    mark_key_label: [*c]u8,

    pub const Place = extern struct {
        x: c_int,
        y: c_int,
        width: c_uint,
        height: c_uint,
    };

    pub const MoveResize = extern struct {
        /// 1 while it goes on.
        active: c_int,
        /// 0 to 7.
        resize_edge: c_int,
    };

    pub const Flags = extern struct {
        mapped: bool,
        focused: bool,
        miniaturized: bool,
        hidden: bool,
        shaded: bool,
        maximized: u16,
        old_maximized: u16,
        fullscreen: bool,
        fullscreen_monitors: [4]c_long,
        omnipresent: bool,
        semi_focused: bool,
        urgent: bool,
        shaped: bool,
        is_gnustep: bool,
        is_dockapp: bool,
        /// By the user.
        icon_moved: bool,
        selected: bool,
        skip_next_animation: bool,
        internal_window: bool,
        changing_workspace: bool,
        inspector_open: bool,
        destroyed: bool,
        menu_open_for_me: bool,
        obscured: bool,
        net_skip_pager: bool,
        net_handle_icon: bool,
        net_show_desktop: bool,
        /// The name is from _NET_WM_NAME.
        net_has_title: bool,
    };
};

/// The one with this window of a program, or with this frame.
pub fn wWindowFor(id: c.Window) ?*Window {
    if (id == c.None) return null;
    const object: *const objects.Object = objects.wObjectOf(id) orelse return null;
    switch (object.parent_type) {
        .window => return @ptrCast(@alignCast(object.parent)),
        .frame => {
            const frame: *const framewin.Frame = @ptrCast(@alignCast(object.parent));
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
    object.parent_type = .window;
    return window;
}

/// The last one of the list. It had the focus longest ago, or never.
pub fn addToList(screen: *screens.Screen, window: *Window) void {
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
pub fn wWindowIsThere(screen: *const screens.Screen, wanted: ?*const Window) c.Bool {
    var next: ?*const Window = screen.focused_window;
    while (next) |window| : (next = window.prev) if (window == wanted) return c.True;
    return c.False;
}

/// Another window hides it completely.
pub fn wWindowIsFullyCovered(window: *const Window) c.Bool {
    const screen: *const screens.Screen = window.screen_ptr;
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
        const core: *const cores.Core = window.frame.*.core;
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
