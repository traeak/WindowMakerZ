//! What the window manager has to know about itself and about the X server, for all
//! screens. See startup.zig for most of it.

const c = @import("common.zig").c;
const keytree = @import("keytree.zig");
const defaults = @import("defaults.zig");
const timers = @import("timers.zig");

pub const State = enum {
    normal,
    exiting,
    restarting,
    /// One of our dialogs or menus waits for an answer.
    modal,
};

pub var program: struct {
    state: State = .normal,
} = .{};

/// The language to use. Null is POSIX or C.
pub var locale: ?[*:0]const u8 = null;

pub var timestamp: struct {
    /// Of the last event that we have received.
    last_event: c.Time = 0,
    /// When the focus was set for the last time.
    focus_change: c.Time = 0,
    /// When the user last started a program with us, or 0.
    launch: c.Time = 0,
} = .{};

/// The files with the configuration. Null until they are read.
pub var domain: struct {
    wmaker: ?*defaults.Domain = null,
    window_attr: ?*defaults.Domain = null,
    root_menu: ?*defaults.Domain = null,
} = .{};

pub var screen_count: c_int = 0;

/// The workspace should not change while something else goes on.
pub var ignore_workspace_change: bool = false;

/// The workspace map is open, so there should not be another one.
pub var process_workspacemap_event: bool = false;

pub var atom: struct {
    /// For all window managers.
    wm: struct {
        state: c.Atom = c.None,
        change_state: c.Atom = c.None,
        protocols: c.Atom = c.None,
        take_focus: c.Atom = c.None,
        delete_window: c.Atom = c.None,
        save_yourself: c.Atom = c.None,
        client_leader: c.Atom = c.None,
        colormap_windows: c.Atom = c.None,
        colormap_notify: c.Atom = c.None,
        ignore_focus_events: c.Atom = c.None,
    } = .{},
    gnustep: struct {
        wm_attr: c.Atom = c.None,
        wm_miniaturize_window: c.Atom = c.None,
        wm_resizebar: c.Atom = c.None,
        titlebar_state: c.Atom = c.None,
    } = .{},
    desktop: struct {
        gtk_object_path: c.Atom = c.None,
    } = .{},
    /// Our own ones.
    wmaker: struct {
        menu: c.Atom = c.None,
        wm_protocols: c.Atom = c.None,
        state: c.Atom = c.None,

        wm_function: c.Atom = c.None,
        noticeboard: c.Atom = c.None,
        command: c.Atom = c.None,

        icon_size: c.Atom = c.None,
        icon_tile: c.Atom = c.None,
        mark_key: c.Atom = c.None,
    } = .{},
} = .{};

const Extension = struct {
    supported: bool = false,
    event_base: c_int = 0,
};

/// Extensions of the X server.
pub var xext: struct {
    shape: Extension = .{},
    xkb: Extension = .{},
    randr: Extension = .{},
    sync: Extension = .{},
} = .{};

/// For the keyboard.
pub var shortcut: struct {
    /// Without the modifiers that do not matter for shortcuts, such as CapsLock and NumLock.
    modifiers_mask: c_uint = 0,

    /// The last key of a sequence that has begun, or null. The next one has to be one of
    /// its first child and the siblings of that.
    curpos: ?*keytree.Node = null,
    /// Changes when the tree of keys is built again.
    tree_version: c_uint = 0,
    /// Runs while more keys may come.
    chain_timer: timers.Timer = 0,
} = .{};
