//! What the parts of the window manager tell each other. The pagers and the window list hear
//! what happens to windows and workspaces, and everything that has a title or a tile when it
//! has to look different.

const common = @import("common.zig");
const Observers = @import("observers.zig").Observers;
const c = common.c;
const gpa = common.gpa;

// Windows

pub var managed: Observers(*c.WWindow) = .{};
/// It is not in the list of windows anymore, but still there.
pub var unmanaged: Observers(*c.WWindow) = .{};
pub var changed_workspace: Observers(*c.WWindow) = .{};
pub var changed_state: Observers(StateChange) = .{};
/// It has got the focus or lost it.
pub var changed_focus: Observers(*c.WWindow) = .{};
/// It was raised or lowered.
pub var changed_stacking: Observers(*c.WWindow) = .{};
pub var changed_name: Observers(*c.WWindow) = .{};

pub const StateChange = struct {
    window: *c.WWindow,
    /// It is on all workspaces now, or only on one again.
    is_omnipresent: bool = false,
};

// Screens

/// The order of all windows.
pub var reset_stacking: Observers(*c.WScreen) = .{};
pub var workspace_created: Observers(*c.WScreen) = .{};
pub var workspace_destroyed: Observers(*c.WScreen) = .{};
/// Another one is shown.
pub var workspace_changed: Observers(*c.WScreen) = .{};
pub var workspace_renamed: Observers(WorkspaceName) = .{};

pub const WorkspaceName = struct { screen: *c.WScreen, workspace: c_int };

// Settings

pub var window_appearance: Observers(Appearance) = .{};
pub var menu_appearance: Observers(Appearance) = .{};
pub var menu_title_appearance: Observers(Appearance) = .{};
/// Always everything, also the tile.
pub var icon_appearance: Observers(void) = .{};

pub const Appearance = struct {
    textures: bool,
    font: bool,
    colors: bool,

    pub fn hasChanged(appearance: Appearance) bool {
        return appearance.textures or appearance.font or appearance.colors;
    }
};

/// `list` is one of the above. `who` has to be removed before it goes away.
pub fn observe(list: anytype, who: anytype, comptime action: anytype) void {
    list.add(gpa, who, action) catch common.oom();
}

pub fn observeForever(list: anytype, comptime action: anytype) void {
    list.addForever(gpa, action) catch common.oom();
}
