//! The parts of wrlib that are in Zig: everything that works on images in
//! memory. The C files read and write files, and talk to the X server.

comptime {
    _ = @import("common.zig");
    _ = @import("image.zig");
    _ = @import("color.zig");
    _ = @import("draw.zig");
    _ = @import("gradient.zig");
    _ = @import("scale.zig");
}
