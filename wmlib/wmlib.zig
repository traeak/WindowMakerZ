//! WMlib: what programs can use to talk to Window Maker. The functions are in WMaker.h.
//!
//! Copyright (C) 1997-2003 Alfredo K. Kojima
//!
//! This library is free software; you can redistribute it and/or
//! modify it under the terms of the GNU Library General Public
//! License as published by the Free Software Foundation; either
//! version 2 of the License, or (at your option) any later version.
//!
//! This library is distributed in the hope that it will be useful,
//! but WITHOUT ANY WARRANTY; without even the implied warranty of
//! MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
//! Library General Public License for more details.
//!
//! You should have received a copy of the GNU Library General Public
//! License along with this library; if not, see
//! <https://www.gnu.org/licenses/>.

const std = @import("std");
const c = @import("c");

/// Stops the program without a message. The usual one needs much of the standard library, and
/// functions that only the linker of Zig supplies.
pub const panic = std.debug.no_panic;

/// Programs may use free() for what they get.
const gpa = std.heap.c_allocator;

const App = struct {
    display: *c.Display,
    screen: c_int,
    main_window: c.Window,
    menu: ?*Menu = null,
    /// For menus and items.
    next_number: c_int = 100,

    fn newNumber(app: *App) c_int {
        defer app.next_number += 1;
        return app.next_number;
    }

    /// Asks the window manager to do something with the program.
    fn request(app: *const App, function: c_long) void {
        var event = std.mem.zeroes(c.XEvent);
        event.xclient = .{
            .type = c.ClientMessage,
            .message_type = c.XInternAtom(app.display, "_WINDOWMAKER_WM_FUNCTION", c.False),
            .format = 32,
            .display = app.display,
            .window = app.main_window,
            .data = .{ .l = .{ function, 0, 0, 0, 0 } },
        };
        const root = c.XRootWindow(app.display, app.screen);
        _ = c.XSendEvent(app.display, root, c.False, c.SubstructureNotifyMask | c.SubstructureRedirectMask, &event);
    }

    fn menuAtom(app: *const App) c.Atom {
        return c.XInternAtom(app.display, "_WINDOWMAKER_MENU", c.False);
    }
};

/// How the lines of a menu begin. src/appmenu.zig reads them.
const Kind = enum(c_int) { begin = 1, end = 2, item = 10, item_with_key = 11, submenu = 12 };

/// Longer texts are refused.
const longest_text = 255;
const longest_key = 4;

const Item = struct {
    tag: c_int,
    line: [:0]const u8,
    does: union(enum) {
        action: struct { function: c.WMMenuAction, data: ?*anyopaque },
        submenu: *Menu,
    },
};

const Menu = struct {
    app: *App,
    number: c_int,
    first_line: [:0]const u8,
    last_line: [:0]const u8,
    items: std.ArrayList(Item) = .empty,

    fn create(app: *App, title: []const u8) error{ OutOfMemory, TooLong }!*Menu {
        if (title.len > longest_text) return error.TooLong;
        const menu = try gpa.create(Menu);
        errdefer gpa.destroy(menu);
        const number = app.next_number;
        const first_line = try print("{d} {d} {s}", .{ @backingInt(Kind.begin), number, title });
        errdefer gpa.free(first_line);
        const last_line = try print("{d} {d}", .{ @backingInt(Kind.end), number });
        menu.* = .{ .app = app, .number = app.newNumber(), .first_line = first_line, .last_line = last_line };
        return menu;
    }

    /// Returns the number that says which item was chosen.
    fn addAction(menu: *Menu, text: []const u8, key: ?[]const u8, function: c.WMMenuAction, data: ?*anyopaque) error{ OutOfMemory, TooLong }!c_int {
        if (text.len > longest_text) return error.TooLong;
        const tag = menu.app.next_number;
        const line = if (key) |its_key| line: {
            if (its_key.len > longest_key) return error.TooLong;
            break :line try print("{d} {d} {d} 1 {s} {s}", .{ @backingInt(Kind.item_with_key), menu.number, tag, its_key, text });
        } else try print("{d} {d} {d} 1 {s}", .{ @backingInt(Kind.item), menu.number, tag, text });
        return menu.add(line, .{ .action = .{ .function = function, .data = data } });
    }

    fn addSubmenu(menu: *Menu, text: []const u8, submenu: *Menu) error{ OutOfMemory, TooLong }!c_int {
        if (text.len > longest_text) return error.TooLong;
        const line = try print("{d} {d} {d} 1 {d} {s}", .{ @backingInt(Kind.submenu), menu.number, menu.app.next_number, submenu.number, text });
        return menu.add(line, .{ .submenu = submenu });
    }

    /// The line already has the next number.
    fn add(menu: *Menu, line: [:0]const u8, does: @FieldType(Item, "does")) error{OutOfMemory}!c_int {
        errdefer gpa.free(line);
        const item = try menu.items.addOne(gpa);
        item.* = .{ .tag = menu.app.newNumber(), .line = line, .does = does };
        return item.tag;
    }

    /// Also in the submenus.
    fn find(menu: *const Menu, tag: c_int) ?*const Item {
        for (menu.items.items) |*item| {
            if (item.tag == tag) return item;
            if (item.does == .submenu) if (item.does.submenu.find(tag)) |found| return found;
        }
        return null;
    }

    /// With a zero after each line. The lines of a submenu follow that of its item.
    fn write(menu: *const Menu, text: *std.ArrayList(u8)) error{OutOfMemory}!void {
        try writeLine(text, menu.first_line);
        for (menu.items.items) |item| {
            try writeLine(text, item.line);
            if (item.does == .submenu) try item.does.submenu.write(text);
        }
        try writeLine(text, menu.last_line);
    }
};

fn print(comptime format: []const u8, args: anytype) error{OutOfMemory}![:0]u8 {
    return std.fmt.allocPrintSentinel(gpa, format, args, 0);
}

fn writeLine(text: *std.ArrayList(u8), line: [:0]const u8) error{OutOfMemory}!void {
    try text.appendSlice(gpa, line[0 .. line.len + 1]);
}

/// The value of the property.
fn describe(menu: *const Menu) error{OutOfMemory}!std.ArrayList(u8) {
    var text: std.ArrayList(u8) = .empty;
    errdefer text.deinit(gpa);
    try writeLine(&text, "WMMenu 0");
    try menu.write(&text);
    // Between the lines, but not at the end
    _ = text.pop();
    return text;
}

// The functions of WMaker.h

pub export fn WMAppCreateWithMain(display: *c.Display, screen: c_int, main_window: c.Window) ?*App {
    const app = gpa.create(App) catch return null;
    app.* = .{ .display = display, .screen = screen, .main_window = main_window };
    return app;
}

/// The window manager finds the windows by itself.
pub export fn WMAppAddWindow(_: *App, _: c.Window) c_int {
    return c.True;
}

pub export fn WMAppSetMainMenu(app: *App, menu: ?*Menu) c_int {
    app.menu = menu;
    return c.True;
}

pub export fn WMHideApplication(app: *App) void {
    app.request(c.WMFHideApplication);
}

pub export fn WMHideOthers(app: *App) void {
    app.request(c.WMFHideOtherApplications);
}

pub export fn WMSetWindowAttributes(display: *c.Display, window: c.Window, attributes: *const c.GNUstepWMAttributes) void {
    // Xlib wants a long for each number
    const numbers = [_]c_ulong{
        attributes.flags,
        attributes.window_style,
        attributes.window_level,
        attributes.reserved,
        attributes.miniaturize_pixmap,
        attributes.close_pixmap,
        attributes.miniaturize_mask,
        attributes.close_mask,
        attributes.extra_flags,
    };
    const atom = c.XInternAtom(display, "_GNUSTEP_WM_ATTR", c.False);
    _ = c.XChangeProperty(display, window, atom, atom, 32, c.PropModeReplace, @ptrCast(&numbers), numbers.len);
}

pub export fn WMMenuCreate(app: *App, title: [*:0]const u8) ?*Menu {
    return Menu.create(app, std.mem.span(title)) catch null;
}

/// Returns -1 if a text is too long. The data is never freed, because menus are not.
pub export fn WMMenuAddItem(
    menu: *Menu,
    text: [*:0]const u8,
    action: c.WMMenuAction,
    data: ?*anyopaque,
    _: c.WMFreeFunction,
    key: ?[*:0]const u8,
) c_int {
    return menu.addAction(std.mem.span(text), if (key) |its_key| std.mem.span(its_key) else null, action, data) catch -1;
}

pub export fn WMMenuAddSubmenu(menu: *Menu, text: [*:0]const u8, submenu: *Menu) c_int {
    return menu.addSubmenu(std.mem.span(text), submenu) catch -1;
}

/// Tells the window manager about the menu.
pub export fn WMRealizeMenus(app: *App) c_int {
    var text = describe(app.menu orelse return c.False) catch return c.False;
    defer text.deinit(gpa);
    _ = c.XChangeProperty(app.display, app.main_window, app.menuAtom(), c.XA_STRING, 8, c.PropModeReplace, text.items.ptr, @intCast(text.items.len));
    return c.True;
}

/// Returns whether the event was for us.
pub export fn WMProcessEvent(app: *App, event: *const c.XEvent) c_int {
    if (event.type != c.ClientMessage) return c.False;
    const message = &event.xclient;
    if (message.format != 32 or message.window != app.main_window or message.message_type != app.menuAtom()) return c.False;
    const time, const what, const number = message.data.l[0..3].*;
    const chosen = 1;
    if (what == chosen) choose(app, @truncate(number), @bitCast(time));
    return c.True;
}

fn choose(app: *const App, tag: c_int, time: c.Time) void {
    const menu = app.menu orelse return;
    const item = menu.find(tag) orelse return;
    switch (item.does) {
        .action => |action| if (action.function) |function| function(action.data, tag, time),
        .submenu => {},
    }
}

test "menu" {
    var app: App = .{ .display = undefined, .screen = 0, .main_window = 0 };
    const main = try Menu.create(&app, "Main");
    const file = try Menu.create(&app, "File");
    try std.testing.expectEqual(102, try main.addAction("Quit now", "^Q", null, null));
    try std.testing.expectEqual(103, try main.addSubmenu("Files", file));
    try std.testing.expectEqual(104, try file.addAction("Open", null, null, null));
    var text = try describe(main);
    defer text.deinit(gpa);
    try std.testing.expectEqualStrings("WMMenu 0\x00" ++ "1 100 Main\x00" ++ "11 100 102 1 ^Q Quit now\x00" ++
        "12 100 103 1 101 Files\x00" ++ "1 101 File\x00" ++ "10 101 104 1 Open\x00" ++ "2 101\x00" ++ "2 100", text.items);
    try std.testing.expectEqualStrings("10 101 104 1 Open", main.find(104).?.line);
    try std.testing.expectEqual(null, main.find(100));
}

test "texts that are too long" {
    var app: App = .{ .display = undefined, .screen = 0, .main_window = 0 };
    const long: [256]u8 = @splat('a');
    const menu = try Menu.create(&app, long[0..255]);
    try std.testing.expectError(error.TooLong, Menu.create(&app, &long));
    try std.testing.expectError(error.TooLong, menu.addAction(&long, null, null, null));
    try std.testing.expectError(error.TooLong, menu.addAction("Item", "12345", null, null));
    try std.testing.expectEqual(101, try menu.addAction(long[0..255], "1234", null, null));
}
