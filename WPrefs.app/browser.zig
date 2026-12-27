//! Directories in columns beside each other: what is chosen in one of them is shown in the next one.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const render = @import("render");
const ui = @import("ui");
const Canvas = render.Canvas;
const Rect = render.Rect;
const gpa = common.gpa;
const io = std.Io.Threaded.global_single_threaded.io();

const title_h = 20;
/// Between two columns.
const space = 4;
const wanted_w = 140;

const Column = struct {
    title: *ui.Widget,
    /// What the title shows.
    name: []const u8 = "",
    list: *ui.Widget,
    /// These rows come first.
    directories: usize = 0,
    browser: *Browser,

    fn selected(column: *const Column) ?usize {
        return column.list.kind.list.selected;
    }

    fn clear(column: *Column) void {
        column.setName("") catch unreachable;
        column.list.kind.list.clear();
        column.directories = 0;
    }

    /// Cut off if it is too long.
    fn setName(column: *Column, name: []const u8) error{OutOfMemory}!void {
        const old = column.name;
        column.name = if (name.len == 0) "" else try shorten(column.browser.bold, name, column.title.place.w - 8);
        column.title.setLabel(column.name);
        gpa.free(old);
    }

    fn paintRow(context: *anyopaque, canvas: Canvas, place: Rect, row: usize, text: []const u8) void {
        const column: *Column = @ptrCast(@alignCast(context));
        const is_directory = row < column.directories;
        const font = if (is_directory) column.browser.bold else column.browser.font;
        const short = shorten(font, text, place.w - @as(i32, if (is_directory) 20 else 8)) catch common.oom();
        defer gpa.free(short);
        canvas.text(font, place.x + 4, place.y, short, ui.colors.black);
        if (!is_directory) return;
        const left = place.x + place.w - 12;
        const right = left + 6;
        const top = place.y + 3;
        const middle = place.y + @divTrunc(place.h, 2);
        const bottom = place.y + place.h - 5;
        canvas.line(left + 1, top, right, middle, ui.colors.dark_gray);
        canvas.line(left + 1, bottom, right, middle, if (column.selected() == row) ui.colors.gray else ui.colors.white);
        canvas.line(left, top, left, bottom, ui.colors.black);
    }
};

pub const Browser = struct {
    host: *host_zig.Host,
    area: *ui.Widget,
    font: *render.Font,
    bold: *render.Font,
    /// Those that are not used are empty. There are always enough to fill the space.
    columns: std.ArrayList(*Column) = .empty,
    used: usize = 0,
    /// What the user has clicked on the last time. Doing it again, as for a double click, changes nothing.
    clicked: ?struct { column: usize, row: ?usize } = null,
    /// The user has chosen something.
    on_choice: host_zig.Callback,
    on_double: host_zig.Callback,

    pub fn create(browser: *Browser, host: *host_zig.Host, place: Rect, on_choice: host_zig.Callback, on_double: host_zig.Callback) error{OutOfMemory}!void {
        browser.* = .{
            .host = host,
            .area = try host.panel.addArea(place, .{ .length = 0, .edge = .scroller, .scroller = .{ .horizontal = true } }),
            .font = host.font,
            .bold = host.boldFontOfSize(12),
            .on_choice = on_choice,
            .on_double = on_double,
        };
        try browser.resize(place);
    }

    fn visible(browser: *const Browser) usize {
        return @intCast(std.math.clamp(@divTrunc(browser.area.place.w, wanted_w), 1, 32));
    }

    fn columnWidth(browser: *const Browser) i32 {
        const n: i32 = @intCast(browser.visible());
        return @divTrunc(browser.area.place.w - (n - 1) * space, n);
    }

    pub fn resize(browser: *Browser, place: Rect) error{OutOfMemory}!void {
        browser.area.place = place;
        browser.area.kind.area.unit = browser.columnWidth() + space;
        while (browser.columns.items.len < browser.visible()) try browser.addColumn();
        browser.arrange();
        for (browser.columns.items) |column| {
            // For its new size
            const list = &column.list.kind.list;
            list.setTop(column.list.place, list.top);
        }
        for (browser.columns.items[0..browser.used], 0..) |column, i| try column.setName(browser.nameOf(i));
    }

    fn addColumn(browser: *Browser) error{OutOfMemory}!void {
        const panel = &browser.host.panel;
        panel.adding_in = browser.area;
        defer panel.adding_in = null;
        const nowhere: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 };
        const column = try gpa.create(Column);
        column.* = .{
            .browser = browser,
            .title = try panel.addLabel(nowhere, .{
                .font = browser.bold,
                .alignment = .center,
                .color = ui.colors.white,
                .background = ui.colors.dark_gray,
                .relief = .sunken,
            }),
            .list = try panel.addList(nowhere, .init(browser.font), .init(browser, onRow)),
        };
        column.list.on_double = .init(browser, onDouble);
        column.list.kind.list.painter = .{ .context = column, .call = Column.paintRow };
        try browser.columns.append(gpa, column);
    }

    /// Puts the columns where they belong, with the last one at the right.
    fn arrange(browser: *Browser) void {
        const panel = &browser.host.panel;
        const hovered: ?i32 = for (browser.columns.items) |column| {
            if (panel.hovered == column.list) break column.list.place.x;
        } else null;
        const place = browser.area.place;
        const area = &browser.area.kind.area;
        const n = @max(browser.used, browser.visible());
        const w = browser.columnWidth();
        area.length = @as(i32, @intCast(n)) * area.unit - space;
        area.offset = area.range(place).last() * area.unit;
        area.scroller.position = null;
        const h = area.viewport(place).h - title_h - 4;
        for (browser.columns.items, 0..) |column, i| {
            const x = place.x + @as(i32, @intCast(i)) * area.unit - area.offset;
            column.title.place = .{ .x = x, .y = place.y, .w = w, .h = title_h };
            column.list.place = .{ .x = x, .y = place.y + title_h + 2, .w = w, .h = h };
            column.title.hidden = i >= n;
            column.list.hidden = i >= n;
            // The mouse may be above another one now, which gets the keys then
            if (hovered == x and i < n) panel.hovered = column.list;
        }
        browser.area.paint();
    }

    fn onRow(browser: *Browser, list: *ui.Widget) void {
        const i = for (browser.columns.items, 0..) |column, i| {
            if (column.list == list) break i;
        } else unreachable;
        const row = browser.columns.items[i].selected();
        const is_same = if (browser.clicked) |last| last.column == i and last.row == row else false;
        browser.clicked = .{ .column = i, .row = row };
        if (!is_same) {
            browser.open(i) catch common.oom();
            browser.arrange();
        }
        browser.on_choice.run();
    }

    fn onDouble(browser: *Browser, _: *ui.Widget) void {
        browser.on_double.run();
    }

    /// The columns behind this one show what is chosen there.
    fn open(browser: *Browser, i: usize) error{OutOfMemory}!void {
        const column = browser.columns.items[i];
        for (browser.columns.items[i + 1 ..]) |other| other.clear();
        browser.used = i + 1;
        if ((column.selected() orelse return) < column.directories) try browser.load();
    }

    /// One more column, for the directory that is chosen in the last one.
    fn load(browser: *Browser) error{OutOfMemory}!void {
        const directory = try browser.path();
        defer gpa.free(directory);
        if (browser.used == browser.columns.items.len) {
            try browser.addColumn();
            browser.arrange();
        }
        const column = browser.columns.items[browser.used];
        browser.used += 1;
        try column.setName(browser.nameOf(browser.used - 1));
        var entries: Entries = try .read(directory);
        defer entries.deinit();
        for (entries.directories.items) |name| try column.list.kind.list.append(name);
        for (entries.files.items) |name| try column.list.kind.list.append(name);
        column.directories = entries.directories.items.len;
        column.list.paint();
    }

    fn nameOf(browser: *const Browser, i: usize) []const u8 {
        return if (i == 0) "/" else browser.columns.items[i - 1].list.selectedRow() orelse "";
    }

    /// Of what is chosen, or with a slash at the end if nothing is in the last column. The caller has to
    /// free it.
    pub fn path(browser: *const Browser) error{OutOfMemory}![:0]u8 {
        var result: std.ArrayList(u8) = .empty;
        defer result.deinit(gpa);
        for (browser.columns.items[0..browser.used]) |column| {
            try result.append(gpa, '/');
            try result.appendSlice(gpa, column.list.selectedRow() orelse break);
        }
        if (result.items.len == 0) try result.append(gpa, '/');
        return gpa.dupeSentinel(u8, result.items, 0);
    }

    /// Shows a file or directory. Returns the end of the path that is not there.
    pub fn setPath(browser: *Browser, wanted: []const u8) error{OutOfMemory}!?[]const u8 {
        for (browser.columns.items) |column| column.clear();
        browser.used = 0;
        browser.clicked = null;
        try browser.load();
        var names = std.mem.tokenizeScalar(u8, wanted, '/');
        const rest = while (names.next()) |name| {
            const column = browser.columns.items[browser.used - 1];
            const list = &column.list.kind.list;
            const row = findRow(list.rows.items, name, true) orelse
                break wanted[@intFromPtr(name.ptr) - @intFromPtr(wanted.ptr) ..];
            list.selected = row;
            if (row >= column.directories) break null;
            try browser.load();
        } else null;
        browser.arrange();
        // They have their size now
        for (browser.columns.items[0..browser.used]) |column| {
            const list = &column.list.kind.list;
            list.setTop(column.list.place, list.selected orelse 0);
            column.list.paint();
        }
        return rest;
    }

    pub const Choice = struct { name: []const u8, is_directory: bool };

    /// In the last column that has one.
    pub fn choice(browser: *const Browser) ?Choice {
        var i = browser.used;
        while (i > 0) {
            i -= 1;
            const column = browser.columns.items[i];
            const row = column.selected() orelse continue;
            return .{ .name = column.list.selectedRow().?, .is_directory = row < column.directories };
        }
        return null;
    }

    /// Chooses the one with this name in the last column, or else none. If it is only the start of a name,
    /// the first one with it counts and is returned.
    pub fn find(browser: *Browser, name: []const u8, whole: bool) ?[]const u8 {
        const column = browser.columns.items[browser.used - 1];
        const list = &column.list.kind.list;
        defer column.list.paint();
        list.selected = if (name.len == 0) null else findRow(list.rows.items, name, whole);
        const row = list.selected orelse return null;
        const place = column.list.place;
        list.setTop(place, row -| @as(usize, @intCast(@divTrunc(@divTrunc(place.h, list.row_h), 2))));
        return list.rows.items[row];
    }
};

fn findRow(rows: []const []const u8, name: []const u8, whole: bool) ?usize {
    return for (rows, 0..) |row, i| {
        if (if (whole) std.mem.eql(u8, row, name) else std.mem.startsWith(u8, row, name)) break i;
    } else null;
}

/// The caller has to free it.
fn shorten(font: *render.Font, text: []const u8, w: i32) error{OutOfMemory}![]const u8 {
    if (font.width(text) <= w) return gpa.dupe(u8, text);
    const dots = "...";
    const dot = font.width(".");
    if (w < 3 * dot) return gpa.dupe(u8, dots[0..@intCast(@max(0, @divTrunc(w, dot)))]);
    var n = text.len;
    while (n > 0 and font.width(text[0..n]) + 3 * dot > w) {
        n -= 1;
        while (n > 0 and text[n] & 0xc0 == 0x80) n -= 1;
    }
    return std.mem.concat(gpa, u8, &.{ text[0..n], dots });
}

/// What is in a directory, sorted. Nothing if it cannot be read. Links count as what they lead to, and
/// not at all if that is missing.
const Entries = struct {
    arena: std.heap.ArenaAllocator,
    directories: std.ArrayList([]const u8) = .empty,
    files: std.ArrayList([]const u8) = .empty,

    fn read(path: []const u8) error{OutOfMemory}!Entries {
        var entries: Entries = .{ .arena = .init(gpa) };
        errdefer entries.deinit();
        const directory = std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch return entries;
        defer directory.close(io);
        var iterator = directory.iterate();
        while (iterator.next(io) catch null) |entry| {
            const stat = directory.statFile(io, entry.name, .{}) catch continue;
            const list = if (stat.kind == .directory) &entries.directories else &entries.files;
            const allocator = entries.arena.allocator();
            try list.append(allocator, try allocator.dupe(u8, entry.name));
        }
        for ([_][][]const u8{ entries.directories.items, entries.files.items }) |names| std.mem.sort([]const u8, names, {}, isBefore);
        return entries;
    }

    fn deinit(entries: *Entries) void {
        entries.arena.deinit();
    }

    fn isBefore(_: void, a: []const u8, b: []const u8) bool {
        return std.mem.order(u8, a, b) == .lt;
    }
};
