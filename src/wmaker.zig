//! The parts of the window manager that are in Zig.

pub const main = @import("main.zig").main;

comptime {
    _ = @import("keytree.zig");
    _ = @import("menu.zig");
    _ = @import("menupaint.zig");
    _ = @import("attributes.zig");
    _ = @import("manage.zig");
    _ = @import("savedstates.zig");
    _ = @import("unmanage.zig");
    _ = @import("window.zig");
    _ = @import("windowfocus.zig");
    _ = @import("windowframe.zig");
    _ = @import("windowplace.zig");
    _ = @import("workspace.zig");
    _ = @import("workspacename.zig");
    _ = @import("x11/client.zig");
    _ = @import("x11/dispatch.zig");
    _ = @import("x11/display.zig");
}
