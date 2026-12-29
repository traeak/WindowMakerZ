//! The parts of the window manager that are in Zig.

pub const main = @import("main.zig").main;

comptime {
    _ = @import("keytree.zig");
    _ = @import("x11/dispatch.zig");
    _ = @import("x11/display.zig");
}
