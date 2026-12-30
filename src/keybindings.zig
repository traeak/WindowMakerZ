//! What keys can do: a number for each command, and the keys that the user has chosen
//! for it.

const std = @import("std");
const c = @import("common.zig").c;

/// One key, or several that are pressed one after the other.
pub const Shortcut = extern struct {
    /// Of the first key.
    modifier: c_uint = 0,
    keycode: c.KeyCode = 0,

    /// How many keys there are. The others are in the lists, which free() can free. They are
    /// null if there is only one.
    chain_length: c_int = 0,
    chain_modifiers: [*c]c_uint = null,
    chain_keycodes: [*c]c.KeyCode = null,
};

/// The keys of each command, see settingshortcuts.zig.
pub var bindings: [count]Shortcut = std.mem.zeroes([count]Shortcut);

/// So long can the text for a key be, with the 0 at the end.
pub const text_size: c_int = 64;

// The commands

// Anywhere

pub const root_menu: c_int = 0;
pub const window_menu: c_int = 1;
pub const window_list: c_int = 2;
pub const keychain_cancel: c_int = 3;

// Window

pub const miniaturize: c_int = 4;
pub const minimize_all: c_int = 5;
pub const hide: c_int = 6;
pub const hide_others: c_int = 7;
pub const maximize: c_int = 8;
pub const maximize_vertically: c_int = 9;
pub const maximize_horizontally: c_int = 10;
pub const maximize_left: c_int = 11;
pub const maximize_right: c_int = 12;
pub const maximize_top: c_int = 13;
pub const maximize_bottom: c_int = 14;
pub const maximize_top_left: c_int = 15;
pub const maximize_top_right: c_int = 16;
pub const maximize_bottom_left: c_int = 17;
pub const maximize_bottom_right: c_int = 18;
pub const maximus: c_int = 19;
pub const select: c_int = 20;
pub const keep_on_top: c_int = 21;
pub const keep_at_bottom: c_int = 22;
pub const omnipresent: c_int = 23;
pub const raise: c_int = 24;
pub const lower: c_int = 25;
pub const raise_or_lower: c_int = 26;
pub const move_resize: c_int = 27;
pub const shade: c_int = 28;
pub const workspace_map: c_int = 29;
pub const focus_next: c_int = 30;
pub const focus_previous: c_int = 31;
pub const focus_left: c_int = 32;
pub const focus_right: c_int = 33;
pub const focus_up: c_int = 34;
pub const focus_down: c_int = 35;
pub const group_next: c_int = 36;
pub const group_previous: c_int = 37;
pub const central: c_int = 38;
pub const mark_set: c_int = 39;
pub const mark_unset: c_int = 40;
pub const mark_bring: c_int = 41;
pub const mark_jump: c_int = 42;
pub const mark_swap: c_int = 43;

pub const close: c_int = 44;

pub const raise_or_lower_dock: c_int = 45;

pub const raise_or_lower_clip: c_int = 46;

// Workspace

pub const workspace1: c_int = 47;
pub const workspace2: c_int = 48;
pub const workspace3: c_int = 49;
pub const workspace4: c_int = 50;
pub const workspace5: c_int = 51;
pub const workspace6: c_int = 52;
pub const workspace7: c_int = 53;
pub const workspace8: c_int = 54;
pub const workspace9: c_int = 55;
pub const workspace10: c_int = 56;
pub const next_workspace: c_int = 57;
pub const previous_workspace: c_int = 58;
pub const last_workspace: c_int = 59;
pub const next_layer: c_int = 60;
pub const previous_layer: c_int = 61;

// Move to workspace

pub const move_workspace1: c_int = 62;
pub const move_workspace2: c_int = 63;
pub const move_workspace3: c_int = 64;
pub const move_workspace4: c_int = 65;
pub const move_workspace5: c_int = 66;
pub const move_workspace6: c_int = 67;
pub const move_workspace7: c_int = 68;
pub const move_workspace8: c_int = 69;
pub const move_workspace9: c_int = 70;
pub const move_workspace10: c_int = 71;
pub const move_next_workspace: c_int = 72;
pub const move_previous_workspace: c_int = 73;
pub const move_last_workspace: c_int = 74;
pub const move_next_layer: c_int = 75;
pub const move_previous_layer: c_int = 76;

// Window shortcuts

pub const window1: c_int = 77;
pub const window2: c_int = 78;
pub const window3: c_int = 79;
pub const window4: c_int = 80;
pub const window5: c_int = 81;
pub const window6: c_int = 82;
pub const window7: c_int = 83;
pub const window8: c_int = 84;
pub const window9: c_int = 85;
pub const window10: c_int = 86;

// Shortcuts to move window between heads

pub const move_12_to_6_head: c_int = 87;
pub const move_6_to_12_head: c_int = 88;

/// Launch a new instance of the active window.
pub const relaunch: c_int = 89;

pub const switch_screen: c_int = 90;

/// Open "run" dialog.
pub const run: c_int = 91;

/// Open "exit" dialog.
pub const exit: c_int = 92;

pub const print_screen: c_int = 93;

pub const print_window: c_int = 94;

pub const print_part: c_int = 95;

/// Only with KEEP_XKB_LOCK_STATUS.
pub const toggle_language: c_int = 96;

pub const count: c_int = if (@hasDecl(c, "KEEP_XKB_LOCK_STATUS")) toggle_language + 1 else toggle_language;
