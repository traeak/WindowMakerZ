//! The part of WPrefs that is written in Zig.

comptime {
    _ = @import("host.zig");
    _ = @import("configurations.zig");
    _ = @import("docks.zig");
    _ = @import("focus.zig");
    _ = @import("icons.zig");
    _ = @import("menupreferences.zig");
    _ = @import("preferences.zig");
    _ = @import("workspace.zig");
}
