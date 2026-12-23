//! wrlib: images in memory and in files, and showing them. Only x11.zig knows
//! about the X server. The C files are for the formats that need other libraries.

comptime {
    _ = @import("common.zig");
    _ = @import("image.zig");
    _ = @import("color.zig");
    _ = @import("draw.zig");
    _ = @import("gradient.zig");
    _ = @import("scale.zig");
    _ = @import("files.zig");
    _ = @import("xpm.zig");
    _ = @import("png.zig");
    _ = @import("pnm.zig");
    _ = @import("pixels.zig");
    _ = @import("x11.zig");
}
