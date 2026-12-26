//! The part of WPrefs that is written in Zig.

comptime {
    _ = @import("host.zig");
    _ = @import("focus.zig");
    _ = @import("menupreferences.zig");
    _ = @import("workspace.zig");
}
