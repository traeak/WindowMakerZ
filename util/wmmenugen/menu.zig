//! The menu that wmmenugen makes.

const std = @import("std");
const common = @import("../common.zig");
const plist = @import("../plist.zig");
const c = common.c;
const tr = common.tr;
const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const PropList = plist.PropList;

pub const Program = struct {
    name: []const u8,
    command: []const u8,
    /// The submenu that it is in. This can be one in others, with slashes between them.
    menu: []const u8,
    kind: Kind = .start,

    pub const Kind = enum { start, start_in_terminal, restart, restart_other, quit };

    fn toList(program: Program, arena: Allocator, terminal: []const u8) Error!*PropList {
        const name = try arena.dupeSentinel(u8, program.name, 0);
        const command = try arena.dupeSentinel(u8, program.command, 0);
        return switch (program.kind) {
            .start => plist.newList(&.{ name, "SHEXEC", try escaped(arena, command, "\\%") }),
            .start_in_terminal => plist.newList(&.{ name, "SHEXEC", try escaped(arena, try inTerminal(arena, terminal, command), "\\%") }),
            .restart => plist.newList(&.{ tr("Restart Window Maker"), "RESTART" }),
            .restart_other => plist.newList(&.{
                try std.fmt.allocPrintSentinel(arena, "{s} {s}", .{ tr("Restart"), name }, 0),
                "RESTART",
                command,
            }),
            .quit => plist.newList(&.{ tr("Exit Window Maker"), "EXIT" }),
        };
    }

    fn lessThan(_: void, a: Program, b: Program) bool {
        return std.ascii.lessThanIgnoreCase(a.name, b.name);
    }
};

/// The shell that starts the terminal must leave the command as it is.
fn inTerminal(arena: Allocator, terminal: []const u8, command: []const u8) Error![:0]u8 {
    const quoted = try escaped(arena, command, "\"`$\\");
    return std.fmt.allocPrintSentinel(arena, "{s} -e \"{s}\"", .{ terminal, quoted }, 0);
}

/// With a backslash before these characters. Window Maker itself has a meaning for backslashes
/// and % in SHEXEC, before the shell gets the command.
fn escaped(arena: Allocator, command: []const u8, special: []const u8) Error![:0]u8 {
    var text: std.ArrayList(u8) = .empty;
    for (command) |char| {
        if (std.mem.findScalar(u8, special, char) != null) try text.append(arena, '\\');
        try text.append(arena, char);
    }
    return text.toOwnedSliceSentinel(arena, 0);
}

pub const Menu = struct {
    name: []const u8,
    menus: std.ArrayList(*Menu) = .empty,
    programs: std.ArrayList(Program) = .empty,

    pub fn isEmpty(menu: *const Menu) bool {
        return menu.menus.items.len == 0 and menu.programs.items.len == 0;
    }

    /// The texts of the program must stay.
    pub fn add(menu: *Menu, arena: Allocator, program: Program) Error!void {
        var at = menu;
        var names = std.mem.tokenizeScalar(u8, program.menu, '/');
        while (names.next()) |name| at = try at.submenu(arena, name);
        try at.programs.append(arena, program);
    }

    /// Or the menu itself, if it has the name.
    fn submenu(menu: *Menu, arena: Allocator, name: []const u8) Error!*Menu {
        if (std.mem.eql(u8, menu.name, name)) return menu;
        for (menu.menus.items) |known| if (std.mem.eql(u8, known.name, name)) return known;
        const new = try arena.create(Menu);
        new.* = .{ .name = name };
        try menu.menus.append(arena, new);
        return new;
    }

    fn lessThan(_: void, a: *Menu, b: *Menu) bool {
        return std.ascii.lessThanIgnoreCase(a.name, b.name);
    }

    /// Sorts it, too. The submenus come first.
    pub fn toList(menu: *Menu, arena: Allocator, terminal: []const u8) Error!*PropList {
        std.mem.sort(*Menu, menu.menus.items, {}, lessThan);
        std.mem.sort(Program, menu.programs.items, {}, Program.lessThan);
        const list = plist.newList(&.{try arena.dupeSentinel(u8, menu.name, 0)});
        for (menu.menus.items) |item| plist.add(list, try item.toList(arena, terminal));
        for (menu.programs.items) |item| plist.add(list, try item.toList(arena, terminal));
        return list;
    }
};

test inTerminal {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings("xterm -e \"top\"", try inTerminal(arena.allocator(), "xterm", "top"));
    try std.testing.expectEqualStrings(
        "my -t -e \"sh -c \\\"echo \\$HOME\\\"\"",
        try inTerminal(arena.allocator(), "my -t", "sh -c \"echo $HOME\""),
    );
}

test escaped {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings("a \\\\\"b\\\\\" 100\\%", try escaped(arena.allocator(), "a \\\"b\\\" 100%", "\\%"));
}

test Menu {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var menu: Menu = .{ .name = "Top" };
    try std.testing.expect(menu.isEmpty());
    for ([_][]const u8{ "Games", "Games/Arcade", "/Games//Arcade/", "Games/Games", "Top", "" }) |path| {
        try menu.add(arena, .{ .name = "a", .command = "b", .menu = path });
    }
    try std.testing.expect(!menu.isEmpty());
    try std.testing.expectEqual(2, menu.programs.items.len);
    try std.testing.expectEqual(1, menu.menus.items.len);
    const games = menu.menus.items[0];
    try std.testing.expectEqual(2, games.programs.items.len);
    try std.testing.expectEqual(1, games.menus.items.len);
    try std.testing.expectEqual(2, games.menus.items[0].programs.items.len);
}
