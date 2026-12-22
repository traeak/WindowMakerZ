//! The parts of WUtil that are written in Zig. They export the C functions
//! declared in WUtil.h. New Zig code should use the containers of the standard
//! library directly.

comptime {
    _ = @import("array.zig");
    _ = @import("hashtable.zig");
    _ = @import("migrate.zig");
    _ = @import("paths.zig");
    _ = @import("proplist.zig");
    _ = @import("userdefaults.zig");
}
