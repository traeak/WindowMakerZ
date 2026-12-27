//! Where the window manager looks for pictures.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const render = @import("render");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;
const Widget = ui.Widget;

pub const Paths = struct {
    host: *host_zig.Host,
    /// In the order of `kinds`.
    lists: [kinds.len]PathList,

    pub const title = N_("Search Path Configuration");
    pub const description = N_("Search paths to use when looking for pixmaps\nand icons.");
    pub const icon = "paths";

    const Kind = struct { setting: [:0]const u8, tab: [:0]const u8, warning: [:0]const u8, default: []const [:0]const u8 };
    const local = "/usr/local/share/" ++ c.PACKAGE_TARNAME;
    const kinds = [_]Kind{
        .{
            .setting = "IconPath",
            .tab = N_("Icon Search Paths"),
            .warning = N_("bad value in option IconPath. Using default path list"),
            .default = &.{
                "~/pixmaps",
                "$XDG_CONFIG_HOME/windowmaker/Icons",
                "/usr/include/X11/pixmaps",
                local ++ "/Icons",
                local ++ "/Pixmaps",
                "/usr/share/" ++ c.PACKAGE_TARNAME ++ "/Icons",
            },
        },
        .{
            .setting = "PixmapPath",
            .tab = N_("Pixmap Search Paths"),
            .warning = N_("bad value in option PixmapPath. Using default path list"),
            .default = &.{ "~/pixmaps", "$XDG_CONFIG_HOME/windowmaker/Pixmaps", local ++ "/Pixmaps" },
        },
    };

    pub fn create(paths: *Paths, host: *host_zig.Host) error{OutOfMemory}!void {
        paths.host = host;
        var labels: [kinds.len][]const u8 = undefined;
        for (&labels, kinds) |*label, kind| label.* = tr(kind.tab);
        const tabs = try host.panel.addTabs(.{ .x = 12, .y = 10, .w = 500, .h = 215 }, host.font, &labels);
        const page = tabs.kind.tabs.inside(tabs.place);
        for (&paths.lists, 0..) |*list, i| {
            host.panel.adding_to = ui.onPage(i);
            try list.create(host, page);
        }
        host.panel.adding_to = null;
    }

    pub fn load(paths: *Paths) error{OutOfMemory}!void {
        for (&paths.lists, kinds) |*list, kind| {
            const found = settings.allTexts(gpa, kind.setting) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Invalid => blk: {
                    common.warning(@src(), tr(kind.warning), .{});
                    break :blk null;
                },
            };
            defer if (found) |texts| gpa.free(texts);
            for (found orelse kind.default) |path| try list.insert(list.missing.items.len, path);
            list.widget.paint();
        }
    }

    pub fn store(paths: *Paths) void {
        for (&paths.lists, kinds) |*list, kind| list.store(kind.setting) catch common.oom();
    }
};

/// The list of one tab, and the buttons that change it.
const PathList = struct {
    host: *host_zig.Host,
    widget: *Widget,
    /// For each row, whether there was no such directory when it was added.
    missing: std.ArrayList(bool) = .empty,
    remove: *Widget,

    const red: ui.Color = .{ .red = 255, .green = 0, .blue = 0, .alpha = 255 };

    fn create(paths: *PathList, host: *host_zig.Host, page: render.Rect) error{OutOfMemory}!void {
        var list: ui.List = .init(host.font);
        list.painter = .{ .context = paths, .call = paintRow };
        const y = page.y + 165;
        const add: ui.Button = .{ .text = tr("Add"), .font = host.font };
        const remove: ui.Button = .{ .text = tr("Remove"), .font = host.font };
        paths.* = .{
            .host = host,
            .widget = try host.panel.addList(.{ .x = page.x + 10, .y = page.y + 10, .w = 480, .h = 147 }, list, null),
            .remove = try host.panel.addButton(.{ .x = page.x + 395, .y = y, .w = 95, .h = 24 }, remove, .init(paths, onRemove)),
        };
        _ = try host.panel.addButton(.{ .x = page.x + 293, .y = y, .w = 95, .h = 24 }, add, .init(paths, onAdd));
    }

    fn paintRow(context: *anyopaque, canvas: render.Canvas, place: render.Rect, row: usize, text: []const u8) void {
        const paths: *PathList = @ptrCast(@alignCast(context));
        canvas.text(paths.host.fontOfSize(12), place.x + 4, place.y, text, if (paths.missing.items[row]) red else ui.colors.black);
    }

    fn insert(paths: *PathList, row: usize, path: [:0]const u8) error{OutOfMemory}!void {
        try paths.missing.insert(gpa, row, !isAccessible(path));
        try paths.widget.kind.list.insert(row, path);
    }

    fn isAccessible(path: [:0]const u8) bool {
        const complete = c.wexpandpath(path) orelse return false;
        defer c.wfree(complete);
        return c.access(complete, c.X_OK) == 0;
    }

    fn onRemove(paths: *PathList, _: *Widget) void {
        const list = &paths.widget.kind.list;
        const row = list.selected orelse return;
        _ = paths.missing.orderedRemove(row);
        list.remove(paths.widget.place, row);
        paths.widget.paint();
    }

    fn onAdd(paths: *PathList, _: *Widget) void {
        paths.addChosen() catch common.oom();
    }

    fn addChosen(paths: *PathList) error{OutOfMemory}!void {
        const panel = c.WMGetOpenPanel(paths.host.screen);
        // Every section uses the same panel
        c.WMSetFilePanelCanChooseFiles(panel, c.False);
        c.WMSetFilePanelCanChooseDirectories(panel, c.True);
        // The button is not pushed while the panel is open
        paths.host.update();
        const chosen = c.WMRunModalFilePanelForDirectory(panel, host_zig.main_window, "/", tr("Select directory"), null);
        paths.host.panel.releaseMouse();
        if (chosen != c.True) return;
        const name: [*:0]u8 = c.WMGetFilePanelFileName(panel) orelse return;
        defer c.wfree(name);
        const path = std.mem.span(name);
        if (path.len == 0) return;
        // Without the slash at the end, except if there is nothing else
        const n = if (path.len > 1 and path[path.len - 1] == '/') path.len - 1 else path.len;
        path[n] = 0;
        const list = &paths.widget.kind.list;
        try paths.insert(if (list.selected) |row| row + 1 else paths.missing.items.len, path[0..n :0]);
        list.scrollToEnd(paths.widget.place);
        paths.widget.paint();
    }

    fn store(paths: *PathList, setting: [:0]const u8) error{OutOfMemory}!void {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const rows = paths.widget.kind.list.rows.items;
        const texts = try arena.allocator().alloc([*:0]const u8, rows.len);
        for (texts, rows) |*text, row| text.* = try arena.allocator().dupeSentinel(u8, row, 0);
        settings.setTexts(setting, texts);
    }
};
