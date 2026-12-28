//! The screen that has the windows of WPrefs.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;

pub const Screen = struct {
    display: *c.Display,
    /// For pictures.
    context: *c.RContext,
    /// Behind all widgets.
    gray: c_ulong,

    pub fn open(display: *c.Display) error{Unsupported}!Screen {
        const context: *c.RContext = c.RCreateContext(display, c.XDefaultScreen(display), null) orelse {
            common.warning(@src(), "%s", .{c.RMessageForError(c.RErrorCode)});
            return error.Unsupported;
        };
        createCutBuffers(display, c.XRootWindow(display, context.screen_number));
        var color: c.XColor = undefined;
        color.red = 0xaeba;
        color.green = 0xaaaa;
        color.blue = 0xaeba;
        color.flags = c.DoRed | c.DoGreen | c.DoBlue;
        const found = c.XAllocColor(display, context.cmap, &color) != 0;
        return .{ .display = display, .context = context, .gray = if (found) color.pixel else context.black };
    }
};

/// Programs that rotate them need all eight. WPrefs does not use them itself.
fn createCutBuffers(display: *c.Display, root: c.Window) void {
    var count: c_int = 0;
    const properties = c.XListProperties(display, root, &count);
    defer if (properties != null) {
        _ = c.XFree(properties);
    };
    const existing: []const c.Atom = if (properties == null) &.{} else properties[0..@intCast(count)];
    for (0..8) |i| {
        const buffer: c.Atom = c.XA_CUT_BUFFER0 + i;
        if (std.mem.findScalar(c.Atom, existing, buffer) == null) _ = c.XStoreBuffer(display, "", 0, @intCast(i));
    }
}
