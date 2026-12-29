//! What the monitor asks when the window manager has crashed. There is no window
//! manager then, and this runs in another process: nothing of the usual state of
//! the program is there.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const colors = @import("x11/colors.zig");
const tr = common.tr;
const dialogwindow = @import("dialogwindow.zig");
const DialogWindow = dialogwindow.DialogWindow;
const Scale = dialogwindow.Scale;
const fonts = @import("fonts.zig");
const iconfile = @import("iconfile.zig");
const paint = @import("paint.zig");
const wdefaults = @import("wdefaults.zig");
const render = @import("render");
const ui = @import("ui");

/// With the usual font.
const width = 295;
const height = 345;

fn at(scale: Scale, x: i32, y: i32, w: i32, h: i32) render.Rect {
    return .{ .x = scale.x(x), .y = scale.y(y), .w = scale.x(w), .h = scale.y(h) };
}

const CrashDialog = struct {
    dialog: DialogWindow,
    action: *ui.Widget,
    done: bool = false,

    fn init(crash: *CrashDialog, context: *c.RContext, signal: c_int) error{OutOfMemory}!void {
        const scale: Scale = .current();
        crash.* = .{ .dialog = undefined, .action = undefined };
        crash.dialog.initAlone(context, scale.x(width), scale.y(height));
        const panel = &crash.dialog.panel;
        const font = fonts.system(.normal, 0);
        if (loadLogo(context)) |logo| _ = try panel.addLabel(at(scale, 10, 10, 64, 64), .{ .font = font, .image = logo });
        _ = try panel.addLabel(
            at(scale, 80, 25, 200, 30),
            .{ .text = paint.textOf(tr("Fatal error")), .font = fonts.system(.bold, scale.y(24)) },
        );
        _ = try panel.addLine(.{ .x = -2, .y = scale.y(80), .w = scale.x(width) + 4, .h = 2 }, .groove);

        var buffer: [512]u8 = undefined;
        _ = c.snprintf(&buffer, buffer.len, tr("Window Maker received signal %i."), signal);
        _ = try panel.addLabel(at(scale, 10, 90, width - 20, 40), .{ .text = paint.textOf(&buffer), .font = font, .alignment = .center });
        // The %s is an address for mail
        _ = c.snprintf(&buffer, buffer.len, tr(" This fatal error occurred probably due to a bug." ++
            " Please fill the included BUGFORM and report it to %s."), @as([*:0]const u8, c.PACKAGE_BUGREPORT));
        _ = try panel.addLabel(
            at(scale, 10, 130, width - 20, 100),
            .{ .text = paint.textOf(&buffer), .font = font, .wrap = true },
        );

        _ = try panel.addFrame(at(scale, 10, 240, width - 20, 50), paint.textOf(tr("What do you want to do now?")), font);
        // In the order of the numbers of the actions
        var items = [_]ui.PopUp.Item{
            .{ .text = paint.textOf(tr("Abort and leave a core file")) },
            .{ .text = paint.textOf(tr("Restart Window Maker")) },
            .{ .text = paint.textOf(tr("Start alternate window manager")) },
        };
        crash.action = try panel.addPopUp(
            at(scale, 45, 260, width - 20 - 70, 20),
            .{ .font = font, .items = &items, .selected = Action.restart },
            null,
        );
        panel.on_arrows = crash.action;
        panel.on_enter = try panel.addButton(
            at(scale, 205, 309, 80, 26),
            .{ .text = paint.textOf(tr("OK")), .font = font, .picture = .{ ui.arrow, ui.pushed_arrow } },
            .init(crash, finish),
        );
    }

    fn finish(crash: *CrashDialog, _: *ui.Widget) void {
        crash.done = true;
    }
};

fn loadLogo(context: *c.RContext) ?*render.Image {
    const path = wdefaults.get_icon_filename("Logo", "WMPanel", null, c.False) orelse return null;
    defer common.free(path);
    return iconfile.load(context, path, ui.colors.gray, 64, 64);
}

pub const Action = struct {
    pub const abort = 0;
    pub const restart = 1;
    pub const start_alternate = 2;
};

pub fn wShowCrashingDialogPanel(signal: c_int) c_int {
    const context = colors.defaultContext() orelse {
        common.err(@src(), tr("cannot open connection for crashing dialog panel. Aborting."), .{});
        return Action.abort;
    };
    defer c.RDestroyContext(context);
    var crash: CrashDialog = undefined;
    crash.init(context, signal) catch common.oom();
    crash.dialog.runAlone(&crash.done);
    defer crash.dialog.deinit();
    return @intCast(crash.action.choice());
}
