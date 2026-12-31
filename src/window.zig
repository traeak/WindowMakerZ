//! The windows that we manage: finding them, and what does not fit elsewhere.

const common = @import("common.zig");
const timers = @import("timers.zig");
const workspaces = @import("workspace.zig");
const cursors = @import("x11/cursors.zig");
const Directions = @import("directions.zig").Directions;
const events = @import("x11/events.zig");
const input = @import("x11/input.zig");
const keybindings = @import("keybindings.zig");
const notifications = @import("notifications.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const rootmenu = @import("rootmenu.zig");
const screens = @import("screen.zig");
const shadow_zig = @import("shadow.zig");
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
pub const Window = struct {
    /// The list by focus: prev had it before.
    prev: ?*Window = null,
    next: ?*Window = null,
    /// See retain() in common.zig.
    references: c_int = 1,
    screen_ptr: *screens.Screen,
    /// What the user has set.
    user_flags: attributes.Attributes = .{},
    /// Which of them.
    defined_user_flags: attributes.Attributes = .{},
    /// What the client wants, or the defaults.
    client_flags: attributes.Attributes = .{},
    /// If it is open.
    inspector: ?*inspector_zig.Inspector = null,
    /// The description of a program has none, see application.zig.
    frame: ?*framewin.Frame = null,
    /// On the screen.
    frame_x: c_int = 0,
    frame_y: c_int = 0,
    /// Before it was maximized or the like.
    old_geometry: Place = .{},
    /// Before it became fullscreen.
    bfs_geometry: Place = .{},
    maximus_x: c_int = 0,
    maximus_y: c_int = 0,
    /// What the client had.
    old_border_width: c_short = 0,
    client_win: c.Window = c.None,
    client_descriptor: objects.Object,
    /// Relative to the root window.
    client: Place = .{},
    /// That the program draws. shadow.zig knows whether it counts.
    shadow: shadow_zig.Shadow = .{},
    /// Null for our dialogs, and mostly for descriptions.
    normal_hints: ?*c.XSizeHints = null,
    /// Null if the client has none.
    wm_hints: ?*c.XWMHints = null,
    /// Null for our dialogs.
    wm_instance: ?[*:0]u8 = null,
    wm_class: ?[*:0]u8 = null,
    /// Null for other programs.
    wm_gnustep_attr: ?*gnustep.Attributes = null,
    transient_for: c.Window = c.None,
    /// So that several programs have one icon.
    fake_group: ?*leaders.Group = null,
    group_id: c.Window = c.None,
    client_leader: c.Window = c.None,
    /// Of the application.
    main_window: c.Window = c.None,
    /// The one that it had before it got a shared icon.
    orig_main_window: c.Window = c.None,
    /// Those that have their own colors.
    cmap_windows: []c.Window = &.{},
    /// What the client has asked for with _NET_WM_MOVERESIZE, while that goes on: see
    /// ewmh.moveresize.
    asked_drag: ?c_int = null,
    /// What the client understands.
    protocols: properties.Protocols = .{},
    /// While the program has to show that it does not hang. See closing.zig.
    answer_timer: timers.Timer = 0,
    focus_mode: FocusMode = .passive,
    /// What we have asked for.
    event_mask: c_long = 0,
    flags: Flags = .{},
    /// Null if it is not miniaturized.
    icon: ?*icons.Icon = null,
    icon_x: c_int = 0,
    icon_y: c_int = 0,
    icon_w: c_int = 0,
    icon_h: c_int = 0,
    /// What the client provides.
    net_icon_image: ?*c.RImage = null,
    type: c.Atom = c.None,
    /// See marks.zig.
    mark_key_label: ?[*:0]u8 = null,

    pub const Place = struct {
        x: c_int = 0,
        y: c_int = 0,
        width: c_uint = 0,
        height: c_uint = 0,
    };

    pub const Flags = struct {
        mapped: bool = false,
        focused: bool = false,
        miniaturized: bool = false,
        hidden: bool = false,
        shaded: bool = false,
        maximized: Directions = .none,
        /// Maximus stays here while the window is maximized in another way.
        old_maximized: Directions = .none,
        /// The monitors changed since it was maximized.
        monitors_changed: bool = false,
        fullscreen: bool = false,
        fullscreen_monitors: [4]c_long = @splat(0),
        omnipresent: bool = false,
        semi_focused: bool = false,
        urgent: bool = false,
        /// The same with _NET_WM_STATE. Ends when it gets the focus.
        demands_attention: bool = false,
        shaped: bool = false,
        /// The frame lets those on the shadow through.
        passes_clicks: bool = false,
        is_gnustep: bool = false,
        is_dockapp: bool = false,
        /// By the user.
        icon_moved: bool = false,
        selected: bool = false,
        skip_next_animation: bool = false,
        internal_window: bool = false,
        changing_workspace: bool = false,
        inspector_open: bool = false,
        destroyed: bool = false,
        menu_open_for_me: bool = false,
        obscured: bool = false,
        /// It did not.
        is_silent: bool = false,
        net_skip_pager: bool = false,
        net_handle_icon: bool = false,
        net_show_desktop: bool = false,
        /// The name is from _NET_WM_NAME.
        net_has_title: bool = false,
    };
};

/// The one with this window of a program, or with this frame.
pub fn wWindowFor(id: c.Window) ?*Window {
    if (id == c.None) return null;
    const object = objects.wObjectOf(id) orelse return null;
    return switch (object.owner) {
        .window => |window| window,
        .frame => |frame| if (frame.flags.is_client_window_frame) @ptrCast(@alignCast(frame.child)) else null,
        else => null,
    };
}

/// Without anything. wWindowDestroy() frees it.
pub fn wWindowCreate(screen: *screens.Screen) *Window {
    const window = common.gpa.create(Window) catch common.oom();
    window.* = .{
        .screen_ptr = screen,
        .client_descriptor = .{ .owner = .{ .window = window }, .handle_mousedown = windowclicks.pressed },
    };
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
    while (last.prev) |prev| last = prev;
    return last;
}

/// Whether it is still among the windows of the screen. What handles other events may lose it.
pub fn wWindowIsThere(screen: *const screens.Screen, wanted: ?*const Window) bool {
    var next: ?*const Window = screen.focused_window;
    while (next) |window| : (next = window.prev) if (window == wanted) return true;
    return false;
}

/// Another window hides it completely.
pub fn wWindowIsFullyCovered(window: *const Window) bool {
    const screen: *const screens.Screen = window.screen_ptr;
    const rect: Rect = .of(window);
    var next: ?*const Window = screen.focused_window;
    while (next) |other| : (next = other.prev) {
        if (other == window or !other.flags.mapped or other.frame == null) continue;
        if (!workspaces.isOnVisible(other)) continue;
        const cover: Rect = .of(other);
        if (cover.x1 <= rect.x1 and cover.y1 <= rect.y1 and cover.x2 >= rect.x2 and cover.y2 >= rect.y2) return true;
    }
    return false;
}

/// They touch each other and can be seen together.
pub fn wWindowObscuresWindow(window: *const Window, other: *const Window) bool {
    if (!isOmnipresent(window) and !isOmnipresent(other) and window.frame.?.workspace != other.frame.?.workspace) return false;
    const a: Rect = .of(window);
    const b: Rect = .of(other);
    return a.x2 >= b.x1 and a.y2 >= b.y1 and a.x1 <= b.x2 and a.y1 <= b.y2;
}

const Rect = struct {
    x1: i64,
    y1: i64,
    x2: i64,
    y2: i64,

    fn of(window: *const Window) Rect {
        const core: *const cores.Core = window.frame.?.core;
        const x: i64 = window.frame_x;
        const y: i64 = window.frame_y;
        return .{ .x1 = x, .y1 = y, .x2 = x + core.width, .y2 = y + core.height };
    }
};

pub fn wWindowSetOmnipresent(window: *Window, wanted: bool) void {
    if (window.flags.omnipresent == wanted) return;
    window.flags.omnipresent = wanted;
    notifications.changed_state.tell(.{ .window = window, .is_omnipresent = true });
}

/// The user can find it with this key.
pub fn wWindowSetMark(window: *Window, label: [*:0]const u8) void {
    wWindowUnsetMark(window);
    window.mark_key_label = common.copyText(label);
    switchmenu.UpdateSwitchMenu(window.screen_ptr, window, switchmenu.news.renamed);
}

pub fn wWindowUnsetMark(window: *Window) void {
    common.free(window.mark_key_label orelse return);
    window.mark_key_label = null;
    switchmenu.UpdateSwitchMenu(window.screen_ptr, window, switchmenu.news.renamed);
}

// Which keys and clicks we get and not the program

pub fn wWindowSetKeyGrabs(window: *const Window) void {
    const frame = window.frame.?.core.window;
    for (&keybindings.bindings, 0..) |key, i| {
        // The last one is only for the middle of a sequence
        if (key.first.code == 0 or i == keybindings.keychain_cancel) continue;
        input.wGrabKey(frame, key.first.code, key.first.modifiers);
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
