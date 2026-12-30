//! Lets the user choose an icon from the directories in the configuration. The
//! other dialogs can be used in the meantime.

const std = @import("std");
const common = @import("common.zig");
const dialogs = @import("dialogs.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const dialogwindow = @import("dialogwindow.zig");
const files = @import("base").files;
const DialogWindow = dialogwindow.DialogWindow;
const Scale = dialogwindow.Scale;
const fonts = @import("fonts.zig");
const iconfile = @import("iconfile.zig");
const imagefile = @import("imagefile.zig");
const paint = @import("paint.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const render = @import("render");
const ui = @import("ui");

const io = std.Io.Threaded.global_single_threaded.io();

pub const IconChooser = struct {
    dialog: DialogWindow,
    owner: Owner,
    font: *render.Font,
    directories: *ui.Widget,
    icons: *ui.Widget,
    preview: *ui.Widget,
    view: *ui.Widget,
    file: *ui.Widget,
    ok: *ui.Widget,

    pub const Owner = struct {
        context: *anyopaque,
        /// Gets the name of the file, or none if there is no choice. The chooser
        /// does not exist any more then.
        call: *const fn (context: *anyopaque, file: ?[:0]const u8) void,
    };

    /// The instance and the class are only for the title.
    pub fn open(screen: *screens.Screen, instance: ?[*:0]const u8, class: ?[*:0]const u8, owner: Owner) *IconChooser {
        return create(screen, instance, class, owner) catch common.oom();
    }

    fn create(screen: *screens.Screen, instance: ?[*:0]const u8, class: ?[*:0]const u8, owner: Owner) error{OutOfMemory}!*IconChooser {
        const chooser = try gpa.create(IconChooser);
        chooser.owner = owner;
        try chooser.fill(screen);
        try chooser.listDirectories();
        const title = try std.fmt.allocPrintSentinel(gpa, "{s}{s}{s}{s}{s}{s}", .{
            tr("Icon Chooser"),
            if (instance != null or class != null) " [" else "",
            paint.textOf(instance orelse null),
            if (instance != null and class != null) "." else "",
            paint.textOf(class orelse null),
            if (instance != null or class != null) "]" else "",
        }, 0);
        defer gpa.free(title);
        chooser.dialog.show(title);
        return chooser;
    }

    /// Without telling the owner.
    pub fn cancel(chooser: *IconChooser) void {
        chooser.dialog.close(chooser, destroy);
    }

    fn destroy(chooser: *IconChooser) void {
        chooser.dialog.deinit();
        gpa.destroy(chooser);
    }

    fn fill(chooser: *IconChooser, screen: *screens.Screen) error{OutOfMemory}!void {
        const scale: Scale = .current();
        chooser.dialog.init(screen, scale.x(450), scale.y(280));
        const panel = &chooser.dialog.panel;
        const font = fonts.system(.normal, 0);
        const bold = fonts.system(.bold, scale.y(12));
        chooser.font = fonts.system(.normal, scale.y(12));

        const lists = [_]struct { [*:0]const u8, i32, i32, **ui.Widget }{
            .{ tr("Directories"), 10, 200, &chooser.directories },
            .{ tr("Icons"), 215, 140, &chooser.icons },
        };
        for (lists) |entry| {
            const name, const x, const w, const widget = entry;
            _ = try panel.addLabel(.{ .x = scale.x(x), .y = scale.y(7), .w = scale.x(w), .h = scale.y(20) }, .{
                .text = paint.textOf(name),
                .font = bold,
                .alignment = .center,
                .color = ui.colors.white,
                .background = ui.colors.dark_gray,
                .relief = .sunken,
            });
            widget.* = try panel.addList(
                .{ .x = scale.x(x), .y = scale.y(30), .w = scale.x(w), .h = scale.y(170) },
                .init(font),
                .init(chooser, chooseRow),
            );
        }
        chooser.preview = try panel.addButton(
            .{ .x = scale.x(365), .y = scale.y(130), .w = scale.x(75), .h = scale.y(26) },
            .{ .text = paint.textOf(tr("Preview")), .font = font },
            .init(chooser, showPictures),
        );
        chooser.view = try panel.addLabel(
            .{ .x = scale.x(365), .y = scale.y(40), .w = scale.x(75), .h = scale.y(75) },
            .{ .font = font, .alignment = .center, .wrap = true, .relief = .sunken },
        );
        _ = try panel.addLabel(
            .{ .x = scale.x(10), .y = scale.y(210), .w = scale.x(80), .h = scale.y(20) },
            .{ .text = paint.textOf(tr("File Name:")), .font = font },
        );
        chooser.file = try panel.addField(.{ .x = scale.x(95), .y = scale.y(210), .w = scale.x(345), .h = scale.y(20) }, font, "", false);
        chooser.ok = try panel.addButton(
            .{ .x = scale.x(360), .y = scale.y(242), .w = scale.x(80), .h = scale.y(26) },
            .{ .text = paint.textOf(tr("OK")), .font = font },
            .init(chooser, finish),
        );
        chooser.ok.setEnabled(false);
        const no = try panel.addButton(
            .{ .x = scale.x(270), .y = scale.y(242), .w = scale.x(80), .h = scale.y(26) },
            .{ .text = paint.textOf(tr("Cancel")), .font = font },
            .init(chooser, finish),
        );
        panel.on_enter = chooser.ok;
        panel.on_escape = no;
        panel.key_filter = .{ .context = @ptrCast(chooser), .call = useKey };
    }

    fn finish(chooser: *IconChooser, button: *ui.Widget) void {
        const owner = chooser.owner;
        const file = if (button == chooser.ok) chooser.result() catch common.oom() else null;
        defer if (file) |name| gpa.free(name);
        chooser.dialog.close(chooser, destroy);
        owner.call(owner.context, file);
    }

    /// Only the name if that is enough to find the file again.
    fn result(chooser: *IconChooser) error{OutOfMemory}!?[:0]const u8 {
        const name = chooser.icons.selectedRow() orelse return null;
        const short = try gpa.dupeSentinel(u8, name, 0);
        const path = chooser.file.text();
        const found = imagefile.FindImage(preferences.icon_path, short);
        defer if (found != null) common.free(found);
        if (std.mem.eql(u8, paint.textOf(found), path)) return short;
        gpa.free(short);
        return try gpa.dupeSentinel(u8, path, 0);
    }

    /// In the order in which they are searched.
    fn listDirectories(chooser: *IconChooser) error{OutOfMemory}!void {
        var paths = std.mem.tokenizeScalar(u8, paint.textOf(preferences.icon_path), ':');
        while (paths.next()) |path| {
            const real = try expand(path);
            defer gpa.free(real);
            const directory = std.Io.Dir.cwd().openDir(io, real, .{}) catch continue;
            directory.close(io);
            try chooser.directories.kind.list.append(path);
        }
        chooser.directories.paint();
    }

    /// Of the shortcuts for the home directory and so on. If one of them means nothing, there is no such folder.
    fn expand(path: []const u8) error{OutOfMemory}![:0]u8 {
        const own = try gpa.dupeSentinel(u8, path, 0);
        defer gpa.free(own);
        return files.expand(own) orelse gpa.dupeSentinel(u8, path, 0);
    }

    fn chooseRow(chooser: *IconChooser, list: *ui.Widget) void {
        (if (list == chooser.directories) chooser.openDirectory() else chooser.viewIcon()) catch common.oom();
    }

    fn openDirectory(chooser: *IconChooser) error{OutOfMemory}!void {
        const path = chooser.directories.selectedRow() orelse return;
        try chooser.file.setText(path);
        chooser.view.kind.label.text = "";
        chooser.view.setImage(null);
        chooser.ok.setEnabled(false);
        const list = &chooser.icons.kind.list;
        list.clear();
        const failed = if (chooser.listFiles(list, path)) null else |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => |other| reasonOf(other),
        };
        list.sort();
        chooser.icons.paint();
        const reason = failed orelse return;

        var buffer: [1024]u8 = undefined;
        const own = try gpa.dupeSentinel(u8, path, 0);
        defer gpa.free(own);
        _ = c.snprintf(&buffer, buffer.len, tr("Could not open directory \"%s\":\n%s"), own.ptr, reason);
        _ = dialogs.wMessageDialog(chooser.dialog.screen.?, tr("Error"), &buffer, tr("OK"), null, null);
    }

    fn reasonOf(e: anyerror) [*:0]const u8 {
        const number: std.c.E = switch (e) {
            error.AccessDenied, error.PermissionDenied => .ACCES,
            error.FileNotFound => .NOENT,
            error.NotDir => .NOTDIR,
            else => return @errorName(e),
        };
        return c.strerror(@backingInt(number));
    }

    fn listFiles(chooser: *IconChooser, list: *ui.List, path: []const u8) !void {
        _ = chooser;
        const real = try expand(path);
        defer gpa.free(real);
        const directory = try std.Io.Dir.cwd().openDir(io, real, .{ .iterate = true });
        defer directory.close(io);
        var entries = directory.iterate();
        while (try entries.next(io)) |entry| {
            const stat = directory.statFile(io, entry.name, .{}) catch continue;
            if (stat.kind == .file and stat.permissions.toMode() & 0o444 != 0) try list.append(entry.name);
        }
    }

    /// With the directory. The caller frees it.
    fn pathOf(chooser: *IconChooser, name: []const u8) error{OutOfMemory}!?[:0]const u8 {
        const directory = try expand(chooser.directories.selectedRow() orelse return null);
        defer gpa.free(directory);
        return try std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ directory, name }, 0);
    }

    fn viewIcon(chooser: *IconChooser) error{OutOfMemory}!void {
        const path = try chooser.pathOf(chooser.icons.selectedRow() orelse return) orelse return;
        defer gpa.free(path);
        try chooser.file.setText(path);
        const place = chooser.view.place;
        const image = iconfile.load(chooser.dialog.context, path, ui.colors.gray, place.w, place.h);
        chooser.view.kind.label.text = if (image == null) paint.textOf(tr("Could not load image file ")) else "";
        chooser.view.setImage(image);
        chooser.ok.setEnabled(image != null);
    }

    fn showPictures(chooser: *IconChooser, button: *ui.Widget) void {
        button.setEnabled(false);
        const list = &chooser.icons.kind.list;
        list.row_h = @max(68, chooser.font.height);
        list.painter = .{ .context = @ptrCast(chooser), .call = paintRow };
        list.setTop(chooser.icons.place, list.top);
        chooser.icons.paint();
    }

    /// The picture with the name in front of it.
    fn paintRow(context: *anyopaque, canvas: render.Canvas, r: render.Rect, row: usize, name: []const u8) void {
        const chooser: *IconChooser = @ptrCast(@alignCast(context));
        const path = (chooser.pathOf(name) catch common.oom()) orelse return;
        defer gpa.free(path);
        const color = if (chooser.icons.kind.list.selected == row) ui.colors.white else ui.colors.gray;
        if (iconfile.load(chooser.dialog.context, path, color, r.w - 2, r.h - 2)) |image| {
            defer image.release();
            canvas.draw(image, r.x + @divTrunc(r.w - image.width, 2), r.y + 2);
        }
        canvas.line(r.x, r.y + r.h - 1, r.x + r.w, r.y + r.h - 1, ui.colors.white);
        const font = chooser.font;
        const x = r.x + @divTrunc(r.w - font.width(name), 2);
        const y = r.y + r.h - 4 - font.height;
        for ([_]i32{ -1, 0, 1 }) |i| for ([_]i32{ -1, 0, 1 }) |j| canvas.text(font, x + i, y + j, name, ui.colors.white);
        canvas.text(font, x, y, name, ui.colors.black);
    }

    /// The arrows are for the icons, the keys for pages for the directories.
    fn useKey(context: *anyopaque, key: ui.Key) bool {
        const chooser: *IconChooser = @ptrCast(@alignCast(context));
        const widget, const symbol: @TypeOf(key.symbol) = switch (key.symbol) {
            .up, .down, .home, .end => .{ chooser.icons, key.symbol },
            .page_up => .{ chooser.directories, .up },
            .page_down => .{ chooser.directories, .down },
            else => return false,
        };
        if (widget.kind.list.key(widget.place, .{ .symbol = symbol })) {
            widget.paint();
            widget.click();
        }
        return true;
    }
};

/// Waits for the result. The caller frees the name.
const Waiter = struct {
    file: [*c]u8 = null,
    done: bool = false,

    fn call(context: *anyopaque, file: ?[:0]const u8) void {
        const waiter: *Waiter = @ptrCast(@alignCast(context));
        if (file) |name| waiter.file = common.copyText(name);
        waiter.done = true;
    }
};

pub fn wIconChooserDialog(screen: *screens.Screen, file: *[*c]u8, instance: [*c]const u8, class: [*c]const u8) c.Bool {
    var waiter: Waiter = .{};
    _ = IconChooser.open(
        screen,
        if (instance != null) instance else null,
        if (class != null) class else null,
        .{ .context = &waiter, .call = Waiter.call },
    );
    DialogWindow.runAmongOthers(&waiter.done);
    file.* = waiter.file;
    return @intFromBool(waiter.file != null);
}
