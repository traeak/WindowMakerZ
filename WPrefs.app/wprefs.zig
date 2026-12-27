//! The part of WPrefs that is written in Zig.

comptime {
    _ = @import("appearance.zig");
    _ = @import("host.zig");
    _ = @import("capture.zig");
    _ = @import("configurations.zig");
    _ = @import("docks.zig");
    _ = @import("expert.zig");
    _ = @import("focus.zig");
    _ = @import("fonts.zig");
    _ = @import("hotcorners.zig");
    _ = @import("icons.zig");
    _ = @import("keyboardshortcuts.zig");
    _ = @import("menu.zig");
    _ = @import("menupreferences.zig");
    _ = @import("mousesettings.zig");
    _ = @import("paths.zig");
    _ = @import("preferences.zig");
    _ = @import("windowhandling.zig");
    _ = @import("workspace.zig");
}
