//! What a window has and what it can do: from the hints of the program, and from the
//! settings of the user, which matter more.

const std = @import("std");
const common = @import("common.zig");
const global = @import("global.zig");
const gnustep_zig = @import("gnustep.zig");
const motif = @import("motif.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const properties = @import("x11/properties.zig");
const wdefaults = @import("wdefaults.zig");
const windowframe = @import("windowframe.zig");
const windowhints = @import("windowhints.zig");
const windowlevels = @import("windowlevels.zig");
const windows = @import("window.zig");
const applications = @import("application.zig");
const c = common.c;
const hasAttribute = common.hasAttribute;

/// What a window can or should not do. All are false by default.
///
/// A program has the same values for all its windows where they are about the program as a whole:
/// those of its leader, see main_window_desc of the application. The inspector saves them under
/// the name of the leader.
pub const Attributes = struct {
    no_titlebar: bool = false,
    no_resizable: bool = false,
    no_closable: bool = false,
    no_miniaturizable: bool = false,
    no_border: bool = false,
    /// Only used with -Dmodelock.
    no_language_button: bool = false,
    no_movable: bool = false,
    no_resizebar: bool = false,
    no_close_button: bool = false,
    no_miniaturize_button: bool = false,
    broken_close: bool = false,
    /// It does not understand WM_DELETE_WINDOW.
    kill_close: bool = false,
    no_shadeable: bool = false,
    omnipresent: bool = false,
    skip_window_list: bool = false,
    skip_switchpanel: bool = false,
    floating: bool = false,
    sunken: bool = false,
    /// It gets all keys while it has the focus.
    no_bind_keys: bool = false,
    /// The same for the mouse.
    no_bind_mouse: bool = false,
    /// It stays when others are hidden.
    no_hide_others: bool = false,
    no_appicon: bool = false,
    shared_appicon: bool = false,
    dont_move_off: bool = false,
    no_focusable: bool = false,
    /// The workspace changes if it asks for the focus.
    focus_across_wksp: bool = false,
    /// And not the one of the client.
    always_user_icon: bool = false,
    start_miniaturized: bool = false,
    start_hidden: bool = false,
    start_maximized: bool = false,
    dont_save_session: bool = false,
    full_maximize: bool = false,
    /// Not for programs that bring their own icon, or have no_appicon.
    emulate_appicon: bool = false,
    /// Of the client.
    ignore_decoration_changes: bool = false,
};

/// Not the root window, which some programs use to say that it belongs to all of theirs.
fn hasOwner(window: *const windows.Window) bool {
    return window.transient_for != c.None and window.transient_for != window.screen_ptr.root_win;
}

/// `workspace` stays the same if the program has no wish.
pub fn wWindowSetupInitialAttributes(window: *windows.Window, level: *c_int, workspace: *c_int) void {
    wdefaults.wDefaultFillAttributes(window.wm_instance, window.wm_class, &window.user_flags, null, c.True);
    window.defined_user_flags = window.user_flags;

    const client = &window.client_flags;
    client.broken_close = false;
    client.kill_close = !window.protocols.DELETE_WINDOW;
    if (hasOwner(window)) {
        client.no_miniaturizable = true;
        client.no_miniaturize_button = true;
    }
    const hints = window.normal_hints.?;
    if (hints.flags & (c.PMinSize | c.PMaxSize) != 0 and hints.min_width == hints.max_width and hints.min_height == hints.max_height) {
        client.no_resizable = true;
        client.no_resizebar = true;
    }

    if (window.wm_gnustep_attr) |wanted| {
        useGnustep(client, wanted);
        level.* = if (wanted.flags & gnustep_zig.given.window_level == 0)
            windowlevels.normal
        else
            // The smallest number is not a level
            @max(@as(c_int, @bitCast(@as(u32, @truncate(wanted.window_level)))), none + 1);
    } else {
        useHints(window, level, workspace);
    }

    // Again, now only what is set for this window
    wdefaults.wDefaultFillAttributes(window.wm_instance, window.wm_class, &window.user_flags, &window.defined_user_flags, c.False);
    const user = &window.user_flags;
    const defined = &window.defined_user_flags;
    if (user.ignore_decoration_changes) {
        inline for (.{ "no_titlebar", "no_resizable", "no_miniaturizable", "no_resizebar", "no_close_button", "no_miniaturize_button", "no_border", "no_movable" }) |name| {
            @field(user, name) = false;
            @field(defined, name) = true;
        }
    }

    // Some do not go together
    if (user.no_appicon and defined.no_appicon) user.emulate_appicon = false;
    if (window.main_window != c.None) {
        const application: ?*const applications.Application = objects.wApplicationOf(window.main_window);
        if (application) |known| if (!known.flags.emulated) {
            user.emulate_appicon = false;
        };
    }
    if (hasOwner(window)) user.emulate_appicon = false;
    if (user.sunken and defined.sunken and user.floating and defined.floating) user.sunken = false;

    // Only the title bar would be left
    client.no_shadeable = hasAttribute(window, "no_titlebar");
    defined.no_shadeable = false;
    if (window.focus_mode == .no_input) client.no_focusable = true;
}

/// No window has this level.
const none = std.math.minInt(c_int);

fn useHints(window: *windows.Window, level: *c_int, workspace: *c_int) void {
    var wanted_workspace: c_int = -1;
    var wanted_level: c_int = none;
    if (@hasDecl(c, "USE_MWM_HINTS")) motif.wMWMCheckClientHints(window);
    windowhints.wNETWMCheckClientHints(window, &wanted_level, &wanted_workspace);
    if (preferences.ignore_gtk_decoration_hints != 0) ignoreGtk(window);

    level.* = if (wanted_level != none)
        wanted_level
    else if (hasAttribute(window, "floating"))
        windowlevels.floating
    else if (hasAttribute(window, "sunken"))
        windowlevels.sunken
    else
        windowlevels.normal;
    if (hasOwner(window)) {
        const owner: ?*const windows.Window = windows.wWindowFor(window.transient_for);
        if (owner) |known| level.* = @max(level.*, known.frame.?.core.stacking.?.window_level);
    }
    if (wanted_workspace >= 0) workspace.* = @rem(wanted_workspace, window.screen_ptr.workspaceCount());
}

fn useGnustep(client: *Attributes, wanted: *const gnustep_zig.Attributes) void {
    if (wanted.flags & gnustep_zig.given.window_style != 0) {
        const style = wanted.window_style;
        const plain = style == gnustep_zig.style.borderless;
        if (plain) client.no_border = true;
        client.no_close_button = style & gnustep_zig.style.closable == 0;
        client.no_closable = client.no_close_button;
        client.no_miniaturize_button = style & gnustep_zig.style.miniaturizable == 0;
        client.no_miniaturizable = client.no_miniaturize_button;
        client.no_resizebar = style & gnustep_zig.style.resizable == 0;
        client.no_resizable = client.no_resizebar;
        // The others need a title bar
        const with_title = gnustep_zig.style.titled | gnustep_zig.style.resizable | gnustep_zig.style.closable | gnustep_zig.style.miniaturizable;
        client.no_titlebar = style & with_title == 0;
    } else {
        inline for (.{ "no_border", "no_titlebar", "no_closable", "no_miniaturizable", "no_resizable", "no_close_button", "no_miniaturize_button", "no_resizebar" }) |name| {
            @field(client, name) = false;
        }
    }
    if (wanted.extra_flags & gnustep_zig.extra.no_application_icon != 0) client.no_appicon = true;
}

/// Programs with GTK draw their own title bar and want none from us.
fn ignoreGtk(window: *windows.Window) void {
    if (properties.wHasProperty(window.client_win, global.atom.desktop.gtk_object_path) == 0) return;
    const client = &window.client_flags;
    client.no_titlebar = false;
    client.no_close_button = false;
    client.no_miniaturize_button = false;
    client.no_resizebar = false;
}

/// How the program gets the focus.
pub fn focusMode(window: *const windows.Window) windows.FocusMode {
    const hints = window.wm_hints orelse return .passive;
    if (hints.flags & c.InputHint == 0) return .passive;
    const takes = window.protocols.TAKE_FOCUS;
    if (hints.input == c.True) return if (takes) .locally_active else .passive;
    return if (takes) .globally_active else .no_input;
}

/// The program tells whether its document has changes that are not saved.
pub fn wWindowUpdateGNUstepAttr(window: *windows.Window, attributes: *const gnustep_zig.Attributes) void {
    if (attributes.flags & gnustep_zig.given.extra_flags == 0) return;
    const has_changes = attributes.extra_flags & gnustep_zig.extra.document_edited != 0;
    if (window.client_flags.broken_close == has_changes) return;
    window.client_flags.broken_close = has_changes;
    // The description of a main window has no frame
    if (window.frame != null) windowframe.wWindowUpdateButtonImages(window);
}
