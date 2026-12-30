//! The settings of a docked application.

const std = @import("std");
const common = @import("common.zig");
const dialogs = @import("dialogs.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const dialogwindow = @import("dialogwindow.zig");
const docks = @import("dock.zig");
const DialogWindow = dialogwindow.DialogWindow;
const Scale = dialogwindow.Scale;
const fonts = @import("fonts.zig");
const IconChooser = @import("iconchooser.zig").IconChooser;
const iconfile = @import("iconfile.zig");
const iconpaint = @import("iconpaint.zig");
const icons = @import("icon.zig");
const imagefile = @import("imagefile.zig");
const paint = @import("paint.zig");
const preferences = @import("preferences.zig");
const wdefaults = @import("wdefaults.zig");
const xinerama = @import("xinerama.zig");
const appicons = @import("appicon.zig");
const screens = @import("screen.zig");
const render = @import("render");
const ui = @import("ui");

const has_drops = @hasDecl(c, "USE_DOCK_XDND");

pub const DockSettings = struct {
    dialog: DialogWindow,
    icon: *appicons.AppIcon,
    /// The icon does not belong to it any more.
    closed: bool = false,
    chooser: ?*IconChooser = null,
    view: *ui.Widget,
    auto_launch: *ui.Widget,
    lock: *ui.Widget,
    command: *ui.Widget,
    paste_command: *ui.Widget,
    drop_command: *ui.Widget,
    file: *ui.Widget,
    browse: *ui.Widget,

    fn open(icon: *appicons.AppIcon) error{OutOfMemory}!void {
        const settings = try gpa.create(DockSettings);
        settings.icon = icon;
        settings.closed = false;
        settings.chooser = null;
        const screen: *screens.Screen = icon.icon.*.core.*.screen_ptr;
        const scale: Scale = .current();
        try settings.fill(screen, scale);
        icon.panel = @ptrCast(settings);
        icon.editing = true;

        // Next to the dock
        const head = xinerama.wGetRectForHead(screen, xinerama.wGetHeadForPointerLocation(screen));
        const w: c_int = settings.dialog.panel.image.width;
        const h: c_int = settings.dialog.panel.image.height;
        const middle = head.pos.x + @divTrunc(@as(c_int, @intCast(head.size.width)), 2);
        const bottom = head.pos.y + @as(c_int, @intCast(head.size.height));
        const x = if (icon.dock != null and icon.dock.*.type == docks.kinds.dock)
            (if (icon.dock.*.on_right_side) middle else middle - w - scale.x(2))
        else
            head.pos.x + @divTrunc(@as(c_int, @intCast(head.size.width)) - w, 2);
        const y = if (icon.y_pos + h > bottom) bottom - h - 3 * scale.y(10) else icon.y_pos;
        settings.dialog.showAt(tr("Docked Application Settings"), x, @max(0, y));
    }

    fn close(settings: *DockSettings) void {
        if (settings.closed) return;
        settings.closed = true;
        settings.icon.panel = null;
        settings.icon.editing = false;
        if (settings.chooser) |chooser| chooser.cancel();
        settings.chooser = null;
        settings.dialog.close(settings, destroy);
    }

    fn destroy(settings: *DockSettings) void {
        settings.dialog.deinit();
        gpa.destroy(settings);
    }

    fn fill(settings: *DockSettings, screen: *screens.Screen, scale: Scale) error{OutOfMemory}!void {
        const size: i32 = preferences.icon_size;
        const icon = settings.icon;
        const x = scale.x(10);
        const margin = scale.y(10);
        const w = scale.x(300);
        const box = scale.y(20);
        const small = scale.y(50);
        const large = scale.y(70);
        const space = scale.y(5);
        const button_h = scale.y(24);
        const h = 4 * margin + size + 2 * box + scale.y(2) + 2 * small + 2 * large + 4 * space + button_h;
        settings.dialog.init(screen, w, h);
        const panel = &settings.dialog.panel;
        const font = fonts.system(.normal, 0);

        settings.view = try panel.addLabel(.{ .x = x, .y = margin, .w = size, .h = size }, .{ .font = font });
        const bold = fonts.system(.bold, scale.y(14));
        const is_dockapp = std.mem.eql(u8, paint.textOf(icon.wm_class), "DockApp");
        _ = try panel.addLabel(
            .{ .x = 2 * x + size, .y = margin + @divTrunc(size - bold.height, 2), .w = scale.x(190), .h = scale.y(18) },
            .{ .text = paint.textOf(if (is_dockapp) icon.wm_instance else icon.wm_class), .font = bold },
        );

        const inner_w = w - 2 * x;
        var y = size + 2 * margin;
        settings.auto_launch = try panel.addButton(.{ .x = x, .y = y, .w = inner_w, .h = box }, .{
            .kind = .@"switch",
            .text = paint.textOf(tr("Start when Window Maker is started")),
            .font = font,
            .selected = icon.auto_launch,
        }, null);
        y += box + scale.y(2);
        settings.lock = try panel.addButton(.{ .x = x, .y = y, .w = inner_w, .h = box }, .{
            .kind = .@"switch",
            .text = paint.textOf(tr("Lock (prevent accidental removal)")),
            .font = font,
            .selected = icon.lock,
        }, null);
        y += box + space;

        settings.command = try addCommand(panel, scale, y, small, tr("Application path and arguments"), icon.command, null, true);
        y += small + space;
        settings.paste_command = try addCommand(
            panel,
            scale,
            y,
            large,
            tr("Command for middle-click launch"),
            icon.paste_command,
            tr("%s will be replaced with current selection"),
            true,
        );
        y += large + space;
        settings.drop_command = try addCommand(
            panel,
            scale,
            y,
            large,
            tr("Command for dragged and dropped files"),
            if (has_drops) icon.dnd_command else null,
            if (has_drops) tr("%d will be replaced with the file name") else tr("XDnD support was not compiled in"),
            has_drops,
        );
        y += large + space;

        _ = try panel.addFrame(.{ .x = x, .y = y, .w = inner_w, .h = small }, paint.textOf(tr("Icon Image")), font);
        settings.file = try panel.addField(
            .{ .x = 2 * x, .y = y + scale.y(20), .w = scale.x(180), .h = scale.y(20) },
            font,
            paint.textOf(wdefaults.wDefaultGetIconFile(icon.wm_instance, icon.wm_class, c.False)),
            true,
        );
        settings.browse = try panel.addButton(
            .{ .x = x + scale.x(200), .y = y + scale.y(18), .w = scale.x(70), .h = scale.y(24) },
            .{ .text = paint.textOf(tr("Browse...")), .font = font },
            .init(settings, chooseIcon),
        );
        y += small + margin;

        const button_w = scale.x(80);
        const ok: render.Rect = .{ .x = x + inner_w - button_w, .y = y, .w = button_w, .h = button_h };
        panel.on_enter = try panel.addButton(ok, .{ .text = paint.textOf(tr("OK")), .font = font }, .init(settings, accept));
        var cancel = ok;
        cancel.x -= button_w + 5;
        panel.on_escape = try panel.addButton(cancel, .{ .text = paint.textOf(tr("Cancel")), .font = font }, .init(settings, refuse));
        try settings.showIcon();
    }

    fn addCommand(
        panel: *ui.Panel,
        scale: Scale,
        y: i32,
        h: i32,
        title: [*:0]const u8,
        text: [*c]const u8,
        help: ?[*:0]const u8,
        enabled: bool,
    ) error{OutOfMemory}!*ui.Widget {
        const font = fonts.system(.normal, 0);
        const x = scale.x(10);
        const color = if (enabled) ui.colors.black else ui.colors.dark_gray;
        const frame = try panel.addFrame(.{ .x = x, .y = y, .w = scale.x(300) - 2 * x, .h = h }, paint.textOf(title), font);
        frame.kind.frame.color = color;
        frame.paint();
        const w = scale.x(260);
        const field = try panel.addField(.{ .x = 2 * x, .y = y + scale.y(20), .w = w, .h = scale.y(20) }, font, paint.textOf(text), enabled);
        if (help) |string| _ = try panel.addLabel(
            .{ .x = 2 * x, .y = y + scale.y(45), .w = w, .h = scale.y(18) },
            .{ .text = paint.textOf(string), .font = font, .color = color },
        );
        return field;
    }

    /// The one of the file in the field.
    fn showIcon(settings: *DockSettings) error{OutOfMemory}!void {
        const name = try nonEmpty(settings.file) orelse return settings.view.setImage(null);
        defer common.free(name);
        const path = imagefile.FindImage(preferences.icon_path, name) orelse {
            common.warning(@src(), tr("could not find icon %s, used in a docked application"), .{name});
            return settings.view.setImage(null);
        };
        defer common.free(path);
        const size: i32 = preferences.icon_size;
        settings.view.setImage(iconfile.load(settings.dialog.context, path, ui.colors.gray, size, size));
    }

    fn chooseIcon(settings: *DockSettings, _: *ui.Widget) void {
        if (settings.chooser != null) return;
        settings.browse.setEnabled(false);
        const icon = settings.icon;
        settings.chooser = .open(
            settings.dialog.screen.?,
            if (icon.wm_instance != null) icon.wm_instance else null,
            if (icon.wm_class != null) icon.wm_class else null,
            .{ .context = @ptrCast(settings), .call = takeIcon },
        );
    }

    fn takeIcon(context: *anyopaque, file: ?[:0]const u8) void {
        const settings: *DockSettings = @ptrCast(@alignCast(context));
        settings.chooser = null;
        settings.browse.setEnabled(true);
        if (file) |name| {
            settings.file.setText(name) catch common.oom();
            settings.showIcon() catch common.oom();
        }
        settings.dialog.update();
    }

    fn refuse(settings: *DockSettings, _: *ui.Widget) void {
        settings.close();
    }

    fn accept(settings: *DockSettings, _: *ui.Widget) void {
        const accepted = settings.apply() catch common.oom();
        if (accepted) settings.close();
    }

    /// Whether it is done.
    fn apply(settings: *DockSettings) error{OutOfMemory}!bool {
        const icon = settings.icon;
        const file = try nonEmpty(settings.file);
        defer if (file) |name| common.free(name);
        if (icons.wIconChangeImageFile(icon.icon, file orelse null) != 0) {
            iconpaint.wIconPaint(icon.icon);
            wdefaults.wDefaultChangeIcon(icon.wm_instance, icon.wm_class, file orelse null);
        } else {
            var buffer: [1024]u8 = undefined;
            _ = c.snprintf(&buffer, buffer.len, tr("Could not open specified icon file: %s"), @as([*:0]const u8, file orelse ""));
            const answer = dialogs.wMessageDialog(settings.dialog.screen.?, tr("Error"), &buffer, tr("OK"), tr("Ignore"), null);
            if (answer == dialogs.Answer.default or settings.closed) return false;
        }

        replace(&icon.command, try commandOf(settings.command));
        // It cannot be found by its name
        if (icon.wm_class == null and icon.wm_instance == null and icon.command != null) icon.forced_dock = true;
        if (has_drops) replace(&icon.dnd_command, try commandOf(settings.drop_command));
        replace(&icon.paste_command, try commandOf(settings.paste_command));
        icon.auto_launch = settings.auto_launch.isSelected();
        icon.lock = settings.lock.isSelected();
        return true;
    }

    fn replace(old: *[*c]u8, new: ?[*:0]u8) void {
        if (old.* != null) common.free(old.*);
        old.* = new orelse null;
    }

    /// A single "-" is none as well.
    fn commandOf(field: *ui.Widget) error{OutOfMemory}!?[*:0]u8 {
        if (std.mem.eql(u8, field.text(), "-")) return null;
        return nonEmpty(field);
    }

    fn nonEmpty(field: *ui.Widget) error{OutOfMemory}!?[*:0]u8 {
        const text = field.text();
        return if (text.len == 0) null else (try gpa.dupeSentinel(u8, text, 0)).ptr;
    }
};

pub fn ShowDockAppSettingsPanel(icon: *appicons.AppIcon) void {
    DockSettings.open(icon) catch common.oom();
}

pub fn DestroyDockAppSettingsPanel(panel: *anyopaque) void {
    const settings: *DockSettings = @ptrCast(@alignCast(panel));
    settings.close();
}
