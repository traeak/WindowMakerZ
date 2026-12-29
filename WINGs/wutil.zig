//! The parts of WUtil that are written in Zig. They export the C functions
//! declared in WUtil.h. New Zig code should use the containers of the standard
//! library directly.

comptime {
    _ = @import("hashtable.zig");
    _ = @import("memory.zig");
    _ = @import("menuparser.zig");
    _ = @import("message.zig");
}
