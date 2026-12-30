//! The menu that a program can give us. It is a property of its main window, a list of
//! lines. wmlib/menu.c writes them:
//!
//!     WMMenu 0                                the version
//!     1 <menu> <title>                        a menu begins
//!     10 <menu> <tag> <enabled> <text>        an entry
//!     11 <menu> <tag> <enabled> <key> <text>  the same with a shortcut
//!     12 <menu> <tag> <enabled> <submenu> <text>
//!                                             the lines of the submenu come next
//!     2 <menu>                                the menu ends

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const global = @import("global.zig");
const menus = @import("menu.zig");
const preferences = @import("preferences.zig");
const properties = @import("x11/properties.zig");
const screens = @import("screen.zig");
const windows = @import("window.zig");
const x11_client = @import("x11/client.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;

const Kind = enum(c_int) { begin = 1, end = 2, item = 10, item_with_key = 11, submenu = 12, _ };

/// The message to the program that an entry was chosen.
const selected = 1;

/// Longer texts are cut off. sscanf() has the same limit below.
const longest_text = 299;
const Text = [longest_text + 1]u8;

const Item = struct { window: c.Window, tag: c_short };

fn itemChosen(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    const item: *const Item = @ptrCast(@alignCast(entry.*.clientdata));
    x11_client.wSendMenuMessage(item.window, selected, item.tag);
}

const Parser = struct {
    screen: *screens.Screen,
    window: c.Window,
    lines: []const [*c]u8,
    next: usize = 1,

    /// The menu that begins in the next line, with its submenus.
    fn menu(self: *Parser) error{BadMenu}!*menus.Menu {
        if (self.next >= self.lines.len) {
            common.warning(@src(), tr("appmenu: incomplete menu in window %lx"), .{self.window});
            return error.BadMenu;
        }
        var kind: c_int = undefined;
        var code: c_int = undefined;
        var length: c_int = undefined;
        const head = self.lines[self.next];
        if (c.sscanf(head, "%i %i %n", &kind, &code, &length) < 2 or kind != @backingInt(Kind.begin)) return self.badLine();
        const title = rest(head, length);
        if (std.mem.len(title) > longest_text) {
            common.warning(@src(), tr("appmenu: menu command size exceeded in window %lx"), .{self.window});
            return error.BadMenu;
        }
        const new: *menus.Menu = menus.wMenuCreateForApp(self.screen, title, @intFromBool(self.next == 1));
        errdefer menus.wMenuDestroy(new, c.True);
        self.next += 1;

        // It is all right if the end is missing
        while (self.next < self.lines.len) {
            const line = self.lines[self.next];
            if (c.sscanf(line, "%i", &kind) != 1) return self.badLine();
            switch (@as(Kind, @fromBackingInt(@intCast(kind)))) {
                .end => {
                    self.next += 1;
                    break;
                },
                .item, .item_with_key => |which| try self.item(new, code, which == .item_with_key),
                .submenu => try self.submenu(new, code),
                else => return self.badLine(),
            }
        }
        return new;
    }

    fn item(self: *Parser, to: *menus.Menu, code: c_int, with_key: bool) error{BadMenu}!void {
        const line = self.lines[self.next];
        var kind: c_int = undefined;
        var its_code: c_int = undefined;
        var tag: c_int = undefined;
        var enabled: c_int = undefined; // We show all as enabled
        var key: Text = undefined;
        var length: c_int = undefined;
        const complete = if (with_key)
            c.sscanf(line, "%i %i %i %i %299s %n", &kind, &its_code, &tag, &enabled, &key, &length) == 5
        else
            c.sscanf(line, "%i %i %i %i %n", &kind, &its_code, &tag, &enabled, &length) == 4;
        if (!complete or its_code != code) return self.badLine();

        const data = gpa.create(Item) catch common.oom();
        data.* = .{ .window = self.window, .tag = @truncate(tag) };
        var text: Text = undefined;
        const entry: *menus.Entry = menus.wMenuInsertCallback(to, -1, shortened(rest(line, length), &text), itemChosen, data);
        if (with_key) entry.rtext = common.copyText(@ptrCast(&key));
        entry.free_cdata = c.free;
        self.next += 1;
    }

    fn submenu(self: *Parser, to: *menus.Menu, code: c_int) error{BadMenu}!void {
        const line = self.lines[self.next];
        var kind: c_int = undefined;
        var its_code: c_int = undefined;
        var tag: c_int = undefined;
        var enabled: c_int = undefined;
        var code_inside: c_int = undefined;
        var length: c_int = undefined;
        if (c.sscanf(line, "%i %i %i %i %i %n", &kind, &its_code, &tag, &enabled, &code_inside, &length) != 5 or
            its_code != code) return self.badLine();
        self.next += 1;

        const inside = try self.menu();
        menus.wMenuEntrySetCascade(to, addEntry(to, rest(line, length)), inside);
    }

    fn badLine(self: *const Parser) error{BadMenu} {
        common.warning(@src(), tr("appmenu: bad menu entry \"%s\" in window %lx"), .{ self.lines[self.next], self.window });
        return error.BadMenu;
    }
};

/// Not in the function above, so that the text is not on the stack once for each level.
fn addEntry(to: *menus.Menu, text: [*:0]const u8) *menus.Entry {
    var buffer: Text = undefined;
    return menus.wMenuInsertCallback(to, -1, shortened(text, &buffer), null, null);
}

fn rest(line: [*c]const u8, start: c_int) [*:0]const u8 {
    return @ptrCast(line + @as(usize, @intCast(start)));
}

fn shortened(text: [*:0]const u8, buffer: *Text) [*:0]const u8 {
    const length = @min(std.mem.len(text), longest_text);
    @memcpy(buffer[0..length], text[0..length]);
    buffer[length] = 0;
    return buffer[0..length :0];
}

/// NULL if the program has none, or if it has an error.
pub fn wAppMenuGet(screen: *screens.Screen, window: c.Window) ?*menus.Menu {
    var list: [*c][*c]u8 = undefined;
    var count: c_int = undefined;
    if (properties.wGetStrings(window, global.atom.wmaker.menu, &list, &count) == 0) return null;
    defer properties.wFreeStrings(list);
    if (count < 1) return null;
    if (!std.mem.eql(u8, std.mem.span(list[0]), "WMMenu 0")) {
        common.warning(@src(), tr("appmenu: unknown version of WMMenu in window %lx: %s"), .{ window, list[0] });
        return null;
    }
    var parser: Parser = .{ .screen = screen, .window = window, .lines = list[0..@intCast(count)] };
    const menu = parser.menu() catch return null;
    menu.parent = null;
    return menu;
}

pub fn wAppMenuDestroy(menu: ?*menus.Menu) void {
    if (menu) |old| menus.wMenuDestroy(old, c.True);
}

/// Shows the menu, next to the window unless a click is needed to focus it.
pub fn wAppMenuMap(shown: ?*menus.Menu, beside: ?*windows.Window) void {
    const menu = shown orelse return;
    if (!menu.flags.mapped) menus.wMenuMap(menu);
    if (beside) |window| if (preferences.focus_mode != preferences.focus.click) {
        // At least so much of it is visible
        const min = 20;
        const edge = if (window.frame_x > min) window.frame_x else min;
        menus.wMenuMove(menu, edge - menu.frame.*.core.*.width, window.frame_y, c.True);
    };
    forAllOpen(menu, cores.wCoreMap);
}

/// It stays as it is, with the submenus that are open, for the next wAppMenuMap().
pub fn wAppMenuUnmap(menu: ?*menus.Menu) void {
    if (menu) |shown| forAllOpen(shown, cores.wCoreUnmap);
}

fn forAllOpen(menu: *menus.Menu, do: *const fn (*const cores.Core) void) void {
    if (menu.flags.mapped) do(menu.frame.*.core);
    if (menu.brother.*.flags.mapped) do(menu.brother.*.frame.*.core);
    for (0..@intCast(menu.cascade_no)) |i| {
        if (menu.cascades[i]) |submenu| forAllOpen(submenu, do);
    }
}
