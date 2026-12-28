//! A window that the user has to finish before anything else.

const common = @import("common.zig");
const host_zig = @import("host.zig");
const Screen = @import("screen.zig").Screen;
const TopLevel = @import("toplevel.zig").TopLevel;
const c = common.c;

pub const Dialog = struct {
    window: TopLevel,
    host: host_zig.Host,
    /// It disappears as soon as this is true.
    done: bool = false,

    /// After all widgets are there, `finish` of the host has to be called.
    pub fn create(dialog: *Dialog, screen: *const Screen, options: TopLevel.Options) error{OutOfMemory}!void {
        dialog.* = .{ .window = undefined, .host = undefined };
        try dialog.window.create(screen, options);
        try dialog.host.initWindow(&dialog.window);
    }

    pub fn destroy(dialog: *Dialog) void {
        dialog.host.deinit();
        dialog.window.destroy();
    }

    /// In the middle of its owner, or else of the screen.
    pub fn placeAbove(dialog: *Dialog, owner: ?*const TopLevel) void {
        const window = &dialog.window;
        const number = window.context.screen_number;
        var x: c_int = 0;
        var y: c_int = 0;
        var w = c.XDisplayWidth(window.display, number);
        var h = c.XDisplayHeight(window.display, number);
        if (owner) |other| {
            x, y = other.frameOrigin(other.id);
            w = other.w;
            h = other.h;
        }
        window.place(x + @divTrunc(w - window.w, 2), y + @divTrunc(h - window.h, 2), .program);
    }

    /// Returns when it is done. The window is still visible then.
    pub fn run(dialog: *Dialog) void {
        dialog.done = false;
        dialog.host.update();
        dialog.window.map();
        dialog.host.runUntil(&dialog.done);
    }
};
