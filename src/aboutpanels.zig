//! The panels with the version and with the license.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const dialogwindow = @import("dialogwindow.zig");
const DialogWindow = dialogwindow.DialogWindow;
const Scale = dialogwindow.Scale;
const fonts = @import("fonts.zig");
const paint = @import("paint.zig");
const render = @import("render");
const ui = @import("ui");

const io = std.Io.Threaded.global_single_threaded.io();

const Kind = enum { info, legal };

/// The two that are open.
var panels: std.EnumArray(Kind, ?*Panel) = .initFill(null);

const Panel = struct {
    dialog: DialogWindow,
    kind: Kind,

    fn close(panel: *Panel) void {
        panels.set(panel.kind, null);
        panel.dialog.hide();
        panel.dialog.deinit();
        gpa.destroy(panel);
    }
};

fn show(screen: *c.WScreen, kind: Kind) error{OutOfMemory}!void {
    if (panels.get(kind)) |open| {
        if (open.dialog.screen == screen) open.dialog.raise();
        return;
    }
    const panel = try gpa.create(Panel);
    panel.* = .{ .dialog = undefined, .kind = kind };
    switch (kind) {
        .info => try fillInfo(&panel.dialog, screen),
        .legal => try fillLegal(&panel.dialog, screen),
    }
    panel.dialog.show(switch (kind) {
        .info => tr("Info"),
        .legal => tr("Legal"),
    });
    panel.dialog.setClose(panel, Panel.close);
    panels.set(kind, panel);
}

export fn wShowInfoPanel(screen: *c.WScreen) void {
    show(screen, .info) catch common.oom();
}

export fn wShowLegalPanel(screen: *c.WScreen) void {
    show(screen, .legal) catch common.oom();
}

fn fillInfo(dialog: *DialogWindow, screen: *c.WScreen) error{OutOfMemory}!void {
    const scale: Scale = .of(screen);
    dialog.init(screen, scale.x(392), scale.y(270));
    const panel = &dialog.panel;
    const allocator = panel.arena.allocator();
    const font = fonts.system(screen, .normal, 0);
    const small = fonts.system(screen, .normal, scale.y(11));

    if (c.WMGetApplicationIconImage(screen.wmscreen)) |image| {
        const logo: *render.Image = @ptrCast(c.RCloneImage(image) orelse return error.OutOfMemory);
        _ = try panel.addLabel(.{ .x = scale.x(30), .y = scale.y(20), .w = scale.x(64), .h = scale.y(64) }, .{ .font = font, .image = logo });
    }

    const x = scale.x(100);
    const w = scale.x(240);
    const line_h = scale.y(3);
    const name = "Window Maker";
    const large = fonts.named(screen, try std.fmt.allocPrintSentinel(allocator, "Lucida Sans,Comic Sans MS,URW Gothic L,Trebuchet MS:italic:pixelsize={d}:antialias=true", .{scale.y(24)}, 0));
    _ = try panel.addLabel(
        .{ .x = x, .y = scale.y(30) - scale.y(2) - line_h, .w = w, .h = scale.y(30) + scale.y(2) },
        .{ .text = name, .font = large, .alignment = .center },
    );
    const name_w = large.width(name);
    _ = try panel.addBar(.{ .x = x + @divTrunc(w - name_w, 2), .y = scale.y(60) - line_h, .w = name_w, .h = line_h }, ui.colors.black);
    const medium = fonts.named(screen, try std.fmt.allocPrintSentinel(allocator, "URW Gothic L,Nimbus Sans L:pixelsize={d}:antialias=true", .{scale.y(16)}, 0));
    _ = try panel.addLabel(
        .{ .x = x, .y = scale.y(60), .w = w, .h = scale.y(24) },
        .{ .text = paint.textOf(tr("Window Manager for X")), .font = medium, .alignment = .center },
    );
    var version: std.ArrayList(u8) = .empty;
    try print(allocator, &version, tr("Version %s"), .{@as([*:0]const u8, c.VERSION)});
    _ = try panel.addLabel(
        .{ .x = scale.x(30), .y = scale.y(95), .w = scale.x(310), .h = scale.y(16) },
        .{ .text = version.items, .font = font, .alignment = .right },
    );

    _ = try panel.addLabel(
        .{ .x = scale.x(15), .y = scale.y(115), .w = scale.x(370), .h = scale.y(105) },
        .{ .text = try description(allocator, screen), .font = small },
    );
    const copyright =
        "Copyright \xc2\xa9 1997-2006 Alfredo K. Kojima\n" ++
        "Copyright \xc2\xa9 1998-2006 Dan Pascu\n" ++
        "Copyright \xc2\xa9 2013-{d} Window Maker Developers Team";
    _ = try panel.addLabel(
        .{ .x = scale.x(15), .y = scale.y(215), .w = scale.x(360), .h = scale.y(60) },
        .{ .text = try std.fmt.allocPrint(allocator, copyright, .{thisYear()}), .font = small },
    );
}

fn thisYear() c_int {
    const now = c.time(null);
    const local = c.localtime(&now) orelse return 2020;
    return @max(2020, local.*.tm_year + 1900);
}

/// What the program runs on and what it can do.
fn description(allocator: std.mem.Allocator, screen: *c.WScreen) error{OutOfMemory}![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    const system = std.posix.uname();
    const name = try systemName(allocator) orelse try allocator.dupeSentinel(u8, std.mem.sliceTo(&system.sysname, 0), 0);
    try print(allocator, &text, tr("Running on: %s (%s)\n"), .{ name.ptr, @as([*:0]const u8, @ptrCast(&system.machine)) });

    const classes = [_][*:0]const u8{ "StaticGray", "GrayScale", "StaticColor", "PseudoColor", "TrueColor", "DirectColor" };
    const visual = screen.w_visual.*;
    try print(allocator, &text, tr("Using visual 0x%x: %s %ibpp "), .{
        @as(c_uint, @truncate(visual.visualid)),
        classes[@intCast(visual.class)],
        @as(c_int, screen.w_depth),
    });
    switch (screen.w_depth) {
        15 => try add(allocator, &text, tr("(32 thousand colors)\n")),
        16 => try add(allocator, &text, tr("(64 thousand colors)\n")),
        24, 32 => try add(allocator, &text, tr("(16 million colors)\n")),
        30, 40 => try add(allocator, &text, tr("(1 billion colors)\n")),
        else => |depth| try print(allocator, &text, tr("(%d colors)\n"), .{@as(c_int, 1) << @intCast(depth)}),
    }

    if (@hasDecl(c, "HAVE_MALLINFO2")) {
        const memory = c.mallinfo2();
        try print(allocator, &text, tr("Total memory allocated: %lu kB (in use: %lu kB)\n"), .{
            (memory.arena + memory.hblkhd) / 1024,
            (memory.uordblks + memory.hblkhd) / 1024,
        });
    }

    try add(allocator, &text, tr("Image formats: "));
    var formats = c.RSupportedFileFormats();
    var first = true;
    while (formats[0] != null) : (formats += 1) {
        if (!first) try add(allocator, &text, ", ");
        first = false;
        try add(allocator, &text, formats[0]);
    }

    try add(allocator, &text, tr("\nAdditional support for: "));
    try add(allocator, &text, "WMSPEC");
    if (@hasDecl(c, "USE_MWM_HINTS")) try add(allocator, &text, ", MWM");
    if (@hasDecl(c, "USE_DOCK_XDND")) try add(allocator, &text, ", XDnD");
    if (@hasDecl(c, "USE_XRES")) try add(allocator, &text, ", XRes");
    if (@hasDecl(c, "USE_XINERAMA")) {
        const heads = screen.xine_info.count;
        try add(allocator, &text, "\n");
        if (@hasDecl(c, "SOLARIS_XINERAMA")) try add(allocator, &text, tr("Solaris "));
        try add(allocator, &text, tr("Xinerama: "));
        try print(allocator, &text, if (heads > 1) tr("%d head(s) found") else tr("%d head found"), .{heads});
    }
    if (@hasDecl(c, "USE_RANDR")) {
        try add(allocator, &text, "\nRandR: ");
        try add(allocator, &text, if (c.w_global.xext.randr.supported != 0) tr("supported") else tr("unsupported"));
    }
    return text.items;
}

fn add(allocator: std.mem.Allocator, text: *std.ArrayList(u8), part: [*c]const u8) error{OutOfMemory}!void {
    try text.appendSlice(allocator, paint.textOf(part));
}

/// The formats are those of printf(), because the translations are.
fn print(allocator: std.mem.Allocator, text: *std.ArrayList(u8), format: [*:0]const u8, args: anytype) error{OutOfMemory}!void {
    var buffer: [512]u8 = undefined;
    const n = @call(.auto, c.snprintf, .{ &buffer, buffer.len, format } ++ args);
    try text.appendSlice(allocator, buffer[0..@min(buffer.len - 1, @as(usize, @intCast(@max(0, n))))]);
}

/// From os-release.
fn systemName(allocator: std.mem.Allocator) error{OutOfMemory}!?[:0]const u8 {
    const text = for ([_][]const u8{ "/etc/os-release", "/usr/lib/os-release" }) |path| {
        break std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(64 * 1024)) catch continue;
    } else {
        common.warning(@src(), tr("no os-release file on the system"), .{});
        return null;
    };
    return prettyName(allocator, text);
}

fn prettyName(allocator: std.mem.Allocator, text: []const u8) error{OutOfMemory}!?[:0]const u8 {
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |line| {
        const prefix = "PRETTY_NAME=";
        if (!std.mem.startsWith(u8, line, prefix)) continue;
        // With the quotes of the shell
        var name: std.ArrayList(u8) = .empty;
        errdefer name.deinit(allocator);
        var escaped = false;
        for (line[prefix.len..]) |character| {
            if (!escaped) switch (character) {
                '\\' => {
                    escaped = true;
                    continue;
                },
                '"', '\'' => continue,
                else => {},
            };
            escaped = false;
            try name.append(allocator, character);
        }
        return try name.toOwnedSliceSentinel(allocator, 0);
    }
    return null;
}

test prettyName {
    const testing = std.testing;
    const name = (try prettyName(testing.allocator, "NAME=\"x\"\nPRETTY_NAME=\"A \\\"B\\\" = 'C'\"\n")).?;
    defer testing.allocator.free(name);
    try testing.expectEqualStrings("A \"B\" = C", name);
    try testing.expectEqual(null, try prettyName(testing.allocator, "NAME=x"));
}

fn fillLegal(dialog: *DialogWindow, screen: *c.WScreen) error{OutOfMemory}!void {
    const scale: Scale = .of(screen);
    const w = scale.x(440);
    const h = scale.y(270);
    dialog.init(screen, w, h);
    const x = scale.x(10);
    const y = scale.y(10);
    _ = try dialog.panel.addLine(.{ .x = x, .y = y, .w = w - 2 * x, .h = h - 2 * y }, .groove);
    _ = try dialog.panel.addLabel(.{ .x = x + scale.x(8), .y = y + scale.y(8), .w = w - 4 * x, .h = h - 4 * y }, .{
        .text = paint.textOf(tr("    Window Maker is free software; you can redistribute it and/or " ++
            "modify it under the terms of the GNU General Public License as " ++
            "published by the Free Software Foundation; either version 2 of the " ++
            "License, or (at your option) any later version.\n\n" ++
            "    Window Maker is distributed in the hope that it will be useful, " ++
            "but WITHOUT ANY WARRANTY; without even the implied warranty " ++
            "of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. " ++
            "See the GNU General Public License for more details.\n\n" ++
            "    You should have received a copy of the GNU General Public " ++
            "License along with this program; if not, see " ++
            "<https://www.gnu.org/licenses/>.")),
        .font = fonts.system(screen, .normal, 0),
        .wrap = true,
    });
}
