//! The screen that gets the backgrounds.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;
const gpa = common.gpa;

pub const Options = struct {
    /// Empty for the usual one
    display: [*:0]const u8 = "",
    dither: bool = true,
    smooth: bool = false,
    /// One picture across all monitors
    stretch: bool = false,
};

pub const Rect = struct { x: c_int, y: c_int, width: c_int, height: c_int };

pub const View = struct {
    display: *c.Display,
    options: Options,
    number: c_int,
    root: c.Window,
    colormap: c.Colormap,
    /// All that we draw has the colors of the screen.
    gc: c.GC,
    depth: c_uint,
    width: c_int,
    height: c_int,
    context: *c.RContext,
    /// Where the pictures are
    monitors: []const Rect,

    pub fn open(options: Options) error{Told}!View {
        const display = c.XOpenDisplay(options.display) orelse {
            common.fatal(@src(), "could not open display", .{});
            return error.Told;
        };
        const number = c.XDefaultScreen(display);
        const width = c.XDisplayWidth(display, number);
        const height = c.XDisplayHeight(display, number);
        const monitors = if (options.stretch) null else findMonitors(display);

        var attributes = std.mem.zeroes(c.RContextAttributes);
        attributes.flags = c.RC_RenderMode | c.RC_DefaultVisual;
        attributes.render_mode = if (options.dither) c.RDitheredRendering else c.RBestMatchRendering;
        const context = c.RCreateContext(display, number, &attributes) orelse {
            common.fatal(@src(), "could not initialize wrlib: %s", .{reason()});
            return error.Told;
        };
        return .{
            .display = display,
            .options = options,
            .number = number,
            .root = c.XDefaultRootWindow(display),
            .colormap = c.XDefaultColormap(display, number),
            .gc = c.XDefaultGC(display, number),
            .depth = @intCast(c.XDefaultDepth(display, number)),
            .width = width,
            .height = height,
            .context = context,
            .monitors = monitors orelse whole: {
                const all = gpa.alloc(Rect, 1) catch common.oom();
                all[0] = .{ .x = 0, .y = 0, .width = width, .height = height };
                break :whole all;
            },
        };
    }

    /// Returns whether the screen or the monitors are not the same as before. The text has the
    /// size of the screen, and the place and size of each monitor.
    pub fn setMonitors(view: *View, text: []const u8) bool {
        var numbers: std.ArrayList(c_int) = .empty;
        defer numbers.deinit(gpa);
        var parts = std.mem.tokenizeScalar(u8, text, ' ');
        while (parts.next()) |part| numbers.append(gpa, std.fmt.parseInt(c_int, part, 10) catch return false) catch common.oom();
        const all = numbers.items;
        if (all.len < 2 or all.len % 4 != 2 or all[0] <= 0 or all[1] <= 0) return false;

        const count = (all.len - 2) / 4;
        const monitors = gpa.alloc(Rect, @max(count, 1)) catch common.oom();
        monitors[0] = .{ .x = 0, .y = 0, .width = all[0], .height = all[1] };
        for (monitors[0..count], 0..) |*monitor, i| {
            const own = all[2 + 4 * i ..][0..4];
            monitor.* = .{ .x = own[0], .y = own[1], .width = own[2], .height = own[3] };
        }
        const is_same = view.width == all[0] and view.height == all[1] and
            std.mem.eql(u8, std.mem.sliceAsBytes(view.monitors), std.mem.sliceAsBytes(monitors));
        if (is_same) {
            gpa.free(monitors);
            return false;
        }
        gpa.free(view.monitors);
        view.width = all[0];
        view.height = all[1];
        view.monitors = monitors;
        return true;
    }

    pub fn newPixmap(view: *const View, width: c_int, height: c_int) c.Pixmap {
        return c.XCreatePixmap(view.display, view.root, @intCast(width), @intCast(height), view.depth);
    }

    pub fn fill(view: *const View, pixmap: c.Pixmap, pixel: c_ulong, width: c_int, height: c_int) void {
        _ = c.XSetForeground(view.display, view.gc, pixel);
        _ = c.XFillRectangle(view.display, pixmap, view.gc, 0, 0, @intCast(width), @intCast(height));
    }
};

/// Nothing if the server knows none.
fn findMonitors(display: *c.Display) ?[]const Rect {
    if (!@hasDecl(c, "USE_XINERAMA") or c.XineramaIsActive(display) == 0) return null;
    var count: c_int = 0;
    const found = c.XineramaQueryScreens(display, &count) orelse return null;
    defer _ = c.XFree(found);
    if (count <= 0) return null;
    const monitors = gpa.alloc(Rect, @intCast(count)) catch common.oom();
    for (monitors, found) |*monitor, info| monitor.* = .{ .x = info.x_org, .y = info.y_org, .width = info.width, .height = info.height };
    return monitors;
}

/// Why wrlib failed.
pub fn reason() [*:0]const u8 {
    return c.RMessageForError(c.RErrorCode);
}
