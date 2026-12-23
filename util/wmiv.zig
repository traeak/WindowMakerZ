//! The parts of wmiv that are in Zig.

/// In wmiv.c.
pub extern fn main(argc: c_int, argv: [*:null]?[*:0]u8) c_int;

comptime {
    _ = @import("orientation.zig");
}
