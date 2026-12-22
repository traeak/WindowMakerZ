//! The parts of WUtil that are written in Zig. They export the C functions
//! declared in WUtil.h. New Zig code should use the containers of the standard
//! library directly.

comptime {
    _ = @import("application.zig");
    _ = @import("array.zig");
    _ = @import("bag.zig");
    _ = @import("data.zig");
    _ = @import("files.zig");
    _ = @import("handlers.zig");
    _ = @import("hashtable.zig");
    _ = @import("memory.zig");
    _ = @import("menuparser.zig");
    _ = @import("message.zig");
    _ = @import("migrate.zig");
    _ = @import("notification.zig");
    _ = @import("paths.zig");
    _ = @import("proplist.zig");
    _ = @import("strings.zig");
    _ = @import("tree.zig");
    _ = @import("userdefaults.zig");
}
