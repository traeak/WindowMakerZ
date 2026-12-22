//! The parts of wrlib that are in Zig: everything that works on images in
//! memory, and finding out the format of files. The C files are for the formats
//! that need other libraries, and talk to the X server.

comptime {
    _ = @import("common.zig");
    _ = @import("image.zig");
    _ = @import("color.zig");
    _ = @import("draw.zig");
    _ = @import("gradient.zig");
    _ = @import("scale.zig");
    _ = @import("files.zig");
    _ = @import("xpm.zig");
    _ = @import("pnm.zig");
}
