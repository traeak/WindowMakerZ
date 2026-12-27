//! A window that the user has to finish before anything else.

const common = @import("common.zig");
const host_zig = @import("host.zig");
const c = common.c;

pub const Dialog = struct {
    window: *c.WMWindow,
    host: host_zig.Host,
    /// It disappears as soon as this is true.
    done: bool = false,

    /// Without an owner it belongs to no other window. After all widgets are there, `finish` has to be
    /// called.
    pub fn create(dialog: *Dialog, screen: *c.WMScreen, owner: ?*c.WMWindow, name: [*:0]const u8, style: c_int, w: i32, h: i32) error{OutOfMemory}!void {
        const window = (if (owner) |other|
            c.WMCreatePanelWithStyleForWindow(other, name, style)
        else
            c.WMCreateWindowWithStyle(screen, name, style)) orelse return error.OutOfMemory;
        c.WMResizeWidget(window, @intCast(w), @intCast(h));
        c.WMSetWindowTitle(window, "");
        dialog.* = .{ .window = window, .host = undefined };
        try dialog.host.initWindow(window);
    }

    pub fn finish(dialog: *Dialog) void {
        c.WMRealizeWidget(dialog.window);
        c.WMMapWidget(dialog.host.box);
        dialog.host.finish();
    }

    pub fn destroy(dialog: *Dialog) void {
        dialog.host.deinit();
        c.WMUnmapWidget(dialog.window);
        c.WMDestroyWidget(dialog.window);
    }

    /// In the middle of its owner, or else of the screen.
    pub fn placeAbove(dialog: *Dialog, owner: ?*c.WMWindow) void {
        const image = dialog.host.panel.image;
        const screen = dialog.host.screen;
        var x: c_int = 0;
        var y: c_int = 0;
        var w: c_int = @intCast(c.WMScreenWidth(screen));
        var h: c_int = @intCast(c.WMScreenHeight(screen));
        if (owner) |other| {
            const corner = c.WMGetViewScreenPosition(host_zig.viewOf(other));
            x = corner.x;
            y = corner.y;
            w = @intCast(c.WMWidgetWidth(other));
            h = @intCast(c.WMWidgetHeight(other));
        }
        c.WMSetWindowInitialPosition(dialog.window, x + @divTrunc(w - image.width, 2), y + @divTrunc(h - image.height, 2));
    }

    /// Returns when it is done. The window is still visible then.
    pub fn run(dialog: *Dialog) void {
        dialog.done = false;
        dialog.host.update();
        c.WMMapWidget(dialog.window);
        dialog.host.runUntil(&dialog.done);
    }
};
