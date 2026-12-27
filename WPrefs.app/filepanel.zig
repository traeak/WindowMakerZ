//! The panel in which the user chooses a file or a directory.

const std = @import("std");
const alert = @import("alert.zig");
const Browser = @import("browser.zig").Browser;
const common = @import("common.zig");
const Dialog = @import("dialog.zig").Dialog;
const host_zig = @import("host.zig");
const render = @import("render");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const Rect = render.Rect;
const wingsText = common.wingsText;

pub const Options = struct {
    title: [:0]const u8,
    /// What it shows at first.
    path: []const u8,
    files: bool = true,
    directories: bool = true,
};

/// Null if the user cancels. The caller has to free the path. That of a directory can end with a slash.
pub fn choose(screen: *c.WMScreen, owner: *c.WMWindow, options: Options) error{OutOfMemory}!?[:0]u8 {
    if (shared == null) {
        const new = try gpa.create(FilePanel);
        try new.create(screen);
        shared = new;
    }
    return shared.?.run(owner, options);
}

/// There is only one, which keeps its size.
var shared: ?*FilePanel = null;

const min_w = 330;
const min_h = 360;

const FilePanel = struct {
    dialog: Dialog,
    options: Options,
    accepted: bool = false,
    title: *ui.Widget,
    line: *ui.Widget,
    browser: Browser,
    label: *ui.Widget,
    field: *ui.Widget,
    ok: *ui.Widget,
    cancel: *ui.Widget,
    /// At the bottom, from the left to the right.
    tools: [all_tools.len]*ui.Widget,

    const Tool = struct {
        /// Where its picture is in the file of WINGs.
        x: c_int,
        y: c_int,
        background: render.Color,
        call: ?fn (*FilePanel) error{OutOfMemory}!void,
    };

    const all_tools = [_]Tool{
        .{ .x = 104, .y = 0, .background = ui.colors.white, .call = delete },
        .{ .x = 104, .y = 24, .background = ui.colors.white, .call = createDirectory },
        .{ .x = 0, .y = 0, .background = ui.colors.gray, .call = goHome },
        .{ .x = 24, .y = 80, .background = ui.colors.white, .call = goToDisk },
        // To unmount the disk. It has never worked.
        .{ .x = 0, .y = 80, .background = ui.colors.white, .call = null },
    };

    fn create(chooser: *FilePanel, screen: *c.WMScreen) error{OutOfMemory}!void {
        chooser.* = undefined;
        try chooser.dialog.create(screen, null, "openFilePanel", c.WMTitledWindowMask | c.WMResizableWindowMask, min_w, min_h);
        c.WMSetWindowMinSize(chooser.window(), min_w, min_h);
        const host = &chooser.dialog.host;
        const panel = &host.panel;
        const places: Places = .init(min_w, min_h);

        _ = try panel.addLabel(.{ .x = 0, .y = 0, .w = 64, .h = 64 }, .{ .font = host.font, .image = alert.programIcon(screen) });
        chooser.title = try panel.addLabel(.{ .x = 64, .y = 0, .w = min_w - 64, .h = 64 }, .{ .font = host.boldFontOfSize(24) });
        chooser.line = try panel.addLine(places.line, .groove);
        try chooser.browser.create(host, places.browser, .init(chooser, onChoice), .init(chooser, accept));
        chooser.label = try panel.addLabel(places.label, .{ .text = wingsText("Name:"), .font = host.font });
        chooser.field = try panel.addField(places.field, host.font, "", true);
        chooser.field.action = .init(chooser, onTyping);
        chooser.field.key_filter = .{ .context = chooser, .call = onKey };
        chooser.ok = try panel.addButton(places.ok, .{ .text = wingsText("OK"), .font = host.font, .picture = .{ ui.arrow, ui.pushed_arrow } }, .init(chooser, onOk));
        chooser.cancel = try panel.addButton(places.cancel, .{ .text = wingsText("Cancel"), .font = host.font }, .init(chooser, onCancel));

        const pictures: ?*c.RImage = c.RLoadImage(host.context, c.WINGS_IMAGES_PATH, 0);
        defer if (pictures) |image| c.RReleaseImage(image);
        inline for (all_tools, &chooser.tools, places.tools) |tool, *widget, place| {
            const action: ui.Action = .init(chooser, struct {
                fn call(own: *FilePanel, _: *ui.Widget) void {
                    if (tool.call) |function| function(own) catch common.oom();
                }
            }.call);
            widget.* = try panel.addButton(place, .{ .text = "", .font = host.font, .images = .{
                .normal = cut(pictures, tool, tool.background),
                .selected = cut(pictures, tool, ui.colors.white),
            } }, action);
            widget.*.enabled = tool.call != null;
            widget.*.paint();
        }

        chooser.dialog.finish();
        chooser.dialog.placeAbove(null);
        c.WMCreateEventHandler(host_zig.viewOf(chooser.window()), c.StructureNotifyMask, onStructure, chooser);
    }

    fn cut(pictures: ?*c.RImage, tool: Tool, background: render.Color) ?*render.Image {
        const image = c.RGetSubImage(pictures orelse return null, tool.x, tool.y, 24, 24) orelse common.oom();
        c.RCombineImageWithColor(image, &.{ .red = background.red, .green = background.green, .blue = background.blue, .alpha = 255 });
        const result: *render.Image = @ptrCast(image);
        host_zig.Host.removeShades(result);
        return result;
    }

    /// The space below the browser stays the same, whatever the size of the window is.
    const Places = struct {
        line: Rect,
        browser: Rect,
        label: Rect,
        field: Rect,
        ok: Rect,
        cancel: Rect,
        tools: [all_tools.len]Rect,

        fn init(w: i32, h: i32) Places {
            var places: Places = .{
                .line = .{ .x = 0, .y = 64, .w = w, .h = 2 },
                .browser = .{ .x = 7, .y = 72, .w = w - 14, .h = h - 160 },
                .label = .{ .x = 7, .y = h - 78, .w = 55, .h = 14 },
                .field = .{ .x = 60, .y = h - 82, .w = w - 70, .h = 24 },
                .ok = .{ .x = w - 85, .y = h - 35, .w = 75, .h = 28 },
                .cancel = .{ .x = w - 165, .y = h - 35, .w = 75, .h = 28 },
                .tools = undefined,
            };
            for (&places.tools, 0..) |*place, i| place.* = .{ .x = 7 + 30 * @as(i32, @intCast(i)), .y = h - 35, .w = 28, .h = 28 };
            return places;
        }
    };

    fn onStructure(event: ?*c.XEvent, data: ?*anyopaque) callconv(.c) void {
        const chooser: *FilePanel = @ptrCast(@alignCast(data));
        if (event.?.type != c.ConfigureNotify) return;
        const w = @max(event.?.xconfigure.width, min_w);
        const h = @max(event.?.xconfigure.height, min_h);
        const image = chooser.dialog.host.panel.image;
        if (w != image.width or h != image.height) chooser.resize(w, h) catch common.oom();
    }

    fn resize(chooser: *FilePanel, w: i32, h: i32) error{OutOfMemory}!void {
        const places: Places = .init(w, h);
        chooser.title.place.w = w - 64;
        chooser.line.place = places.line;
        chooser.label.place = places.label;
        chooser.field.place = places.field;
        chooser.ok.place = places.ok;
        chooser.cancel.place = places.cancel;
        for (chooser.tools, places.tools) |tool, place| tool.place = place;
        try chooser.browser.resize(places.browser);
        try chooser.dialog.host.resize(w, h);
    }

    fn run(chooser: *FilePanel, owner: *c.WMWindow, options: Options) error{OutOfMemory}!?[:0]u8 {
        chooser.options = options;
        chooser.title.setLabel(options.title);
        c.WMChangePanelOwner(chooser.dialog.window, owner);
        try chooser.show(options.path);
        chooser.dialog.host.panel.setFocus(chooser.field);
        chooser.dialog.run();
        // The next time it may belong to another window, which has to be known before it appears
        c.WMCloseWindow(chooser.dialog.window);
        return if (chooser.accepted) try chooser.path() else null;
    }

    fn window(chooser: *FilePanel) *c.WMWindow {
        return chooser.dialog.window;
    }

    fn tell(chooser: *FilePanel, message: []const u8) void {
        _ = alert.ask(chooser.dialog.host.screen, chooser.window(), wingsText("Error"), message, .{ wingsText("OK"), null, null });
    }

    fn complain(chooser: *FilePanel, format: [*:0]const u8, args: anytype) error{OutOfMemory}!void {
        const message = try common.print(format, args);
        defer gpa.free(message);
        chooser.tell(message);
    }

    // The path

    /// The part that is missing goes to the field, or the name of the file.
    fn show(chooser: *FilePanel, wanted: []const u8) error{OutOfMemory}!void {
        const rest = try chooser.browser.setPath(wanted);
        const choice = chooser.browser.choice();
        const is_file = choice != null and !choice.?.is_directory;
        try chooser.field.setText(if (is_file) choice.?.name else rest orelse "");
    }

    /// What is chosen, or else what is in the field. The caller has to free it.
    fn path(chooser: *FilePanel) error{OutOfMemory}![:0]u8 {
        const chosen = try chooser.browser.path();
        if (chosen[chosen.len - 1] != '/') return chosen;
        defer gpa.free(chosen);
        const typed = chooser.field.text();
        return std.mem.concatWithSentinel(gpa, u8, &.{ if (std.mem.startsWith(u8, typed, "/")) "" else chosen, typed }, 0);
    }

    fn onChoice(chooser: *FilePanel) void {
        const choice = chooser.browser.choice();
        chooser.field.setText(if (choice == null or choice.?.is_directory) "" else choice.?.name) catch common.oom();
    }

    /// Completes the name, but not when the user removes something.
    fn onTyping(chooser: *FilePanel, field: *ui.Widget) void {
        const has_removed = field.kind.field.has_removed;
        const typed = field.text().len;
        const name = chooser.browser.find(field.text(), has_removed) orelse return;
        if (has_removed) return;
        field.setText(name) catch common.oom();
        field.selectFrom(typed);
    }

    fn onKey(context: *anyopaque, _: *ui.Widget, key: ui.Key) bool {
        const chooser: *FilePanel = @ptrCast(@alignCast(context));
        if (key.symbol != .enter) return false;
        chooser.accept();
        return true;
    }

    // The buttons

    fn onOk(chooser: *FilePanel, _: *ui.Widget) void {
        chooser.accept();
    }

    fn onCancel(chooser: *FilePanel, _: *ui.Widget) void {
        chooser.accepted = false;
        chooser.dialog.done = true;
    }

    fn accept(chooser: *FilePanel) void {
        if (!chooser.fits()) return;
        const file = chooser.path() catch common.oom();
        defer gpa.free(file);
        if (c.access(file, c.F_OK) != 0)
            return chooser.tell(wingsText("File does not exist."));
        chooser.accepted = true;
        chooser.dialog.done = true;
    }

    /// Whether it is of the wanted kind. What is typed may be anything.
    fn fits(chooser: *FilePanel) bool {
        const has_typed = chooser.field.text().len > 0;
        const choice = chooser.browser.choice();
        if (choice != null and !choice.?.is_directory) return chooser.options.files;
        return chooser.options.directories or has_typed;
    }

    fn goHome(chooser: *FilePanel) error{OutOfMemory}!void {
        try chooser.show(std.mem.span(@as([*:0]const u8, c.wgethomedir() orelse return)));
    }

    fn goToDisk(chooser: *FilePanel) error{OutOfMemory}!void {
        const directory: [*:0]const u8 = c.WINGsConfiguration.floppyPath;
        const is_directory = isDirectory(directory) orelse
            return chooser.complain(wingsText("An error occurred browsing '%s'."), .{directory});
        if (!is_directory) return chooser.complain(wingsText("'%s' is not a directory."), .{directory});
        try chooser.show(std.mem.span(directory));
    }

    fn createDirectory(chooser: *FilePanel) error{OutOfMemory}!void {
        const typed = try alert.askText(chooser.dialog.host.screen, chooser.window(), wingsText("Create Directory"), wingsText("Enter directory name"), "") orelse return;
        defer gpa.free(typed);
        const chosen = try chooser.path();
        defer gpa.free(chosen);
        // Beside a file, not in it
        const around = if (isDirectory(chosen) orelse true) chosen else std.fs.path.dirname(chosen) orelse "/";
        const complete = try std.mem.concat(gpa, u8, if (std.mem.startsWith(u8, typed, "/")) &.{typed} else &.{ around, "/", typed });
        defer gpa.free(complete);
        const directory = try normalize(complete);
        defer gpa.free(directory);
        if (c.mkdir(directory, 0o777) != 0)
            return chooser.complain(wingsText("Can not create %s: %s"), .{ directory.ptr, reason() });
        try chooser.show(directory);
    }

    fn delete(chooser: *FilePanel) error{OutOfMemory}!void {
        const chosen = try chooser.path();
        defer gpa.free(chosen);
        const file = try normalize(chosen);
        defer gpa.free(file);
        const is_directory = isDirectory(file) orelse
            return chooser.complain(wingsText("Can not find %s: %s"), .{ file.ptr, reason() });
        const question = try common.print(wingsText("Delete %s %s?"), .{ wingsText(if (is_directory) "directory" else "file").ptr, file.ptr });
        defer gpa.free(question);
        const answer = alert.ask(chooser.dialog.host.screen, chooser.window(), wingsText("Warning"), question, .{ wingsText("OK"), wingsText("Cancel"), null });
        if (answer != .default) return;
        if (c.remove(file) != 0)
            return chooser.complain(wingsText("Removing %s failed: %s"), .{ file.ptr, reason() });
        try chooser.show(std.fs.path.dirname(file) orelse "/");
    }
};

/// Of the last call. It has to be used before anything else is called.
fn reason() [*:0]const u8 {
    return c.strerror(std.c._errno().*);
}

/// Null if it is not there.
fn isDirectory(path: [*:0]const u8) ?bool {
    var stat: c.struct_stat = undefined;
    if (c.stat(path, &stat) != 0) return null;
    return stat.st_mode & c.S_IFMT == c.S_IFDIR;
}

/// Without slashes that mean nothing. The caller has to free it.
fn normalize(path: []const u8) error{OutOfMemory}![:0]u8 {
    var result: std.ArrayList(u8) = .empty;
    defer result.deinit(gpa);
    for (path, 0..) |character, i| {
        if (character != '/' or i == 0 or path[i - 1] != '/') try result.append(gpa, character);
    }
    if (result.items.len > 1 and result.getLast() == '/') _ = result.pop();
    return gpa.dupeSentinel(u8, result.items, 0);
}
