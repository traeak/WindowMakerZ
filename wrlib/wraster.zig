//! wrlib: images in memory and in files, and showing them. Only x11.zig knows
//! about the X server.

comptime {
    _ = @import("common.zig");
    _ = @import("image.zig");
    _ = @import("color.zig");
    _ = @import("draw.zig");
    _ = @import("gradient.zig");
    _ = @import("scale.zig");
    _ = @import("files.zig");
    _ = @import("xpm.zig");
    if (@hasDecl(@import("config"), "USE_JXL")) _ = @import("jxl.zig");
    if (@hasDecl(@import("config"), "USE_WEBP")) _ = @import("webp.zig");
    _ = @import("jpeg.zig");
    _ = @import("png.zig");
    _ = @import("pnm.zig");
    _ = @import("pixels.zig");
    _ = @import("x11.zig");
}
