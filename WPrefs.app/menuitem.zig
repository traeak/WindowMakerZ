//! What an item of the applications menu does, and how that is written in the file of the menu.

const std = @import("std");
const base = @import("base");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const PropList = base.proplist.PropList;

const Error = error{OutOfMemory};
const Text = [:0]const u8;

/// The internal commands, in the order of the list in WPrefs.
const commands = [_]Text{
    "ARRANGE_ICONS",
    "HIDE_OTHERS",
    "SHOW_ALL",
    "EXIT",
    "SHUTDOWN",
    "RESTART",
    // With the name of another window manager
    "RESTART",
    "SAVE_SESSION",
    "CLEAR_SESSION",
    "REFRESH",
    "INFO_PANEL",
    "LEGAL_PANEL",
};

/// The texts belong to it. A null is for one that the user has never entered.
pub const Data = union(enum) {
    /// Runs a program.
    exec: struct { command: ?Text = null, shortcut: ?Text = null },
    internal: struct { command: Command = .arrange_icons, parameter: ?Text = null, shortcut: ?Text = null },
    /// A menu from a file.
    external: struct { path: ?Text = null },
    /// Menus that a program writes, in one of the two formats.
    pipe: Pipe,
    plist_pipe: Pipe,
    /// The files in some directories.
    directory: struct { paths: ?Text = null, command: ?Text = null, strip_extensions: bool = false },
    workspaces,
    windows,

    pub const Command = enum {
        arrange_icons,
        hide_others,
        show_all,
        exit,
        shutdown,
        restart,
        start_other,
        save_session,
        clear_session,
        refresh,
        info_panel,
        legal_panel,

        /// What the parameter of the command is.
        pub fn option(command: Command) enum { none, quick, window_manager } {
            return switch (command) {
                .exit, .shutdown => .quick,
                .start_other => .window_manager,
                else => .none,
            };
        }
    };

    pub const Pipe = struct {
        command: ?Text = null,
        /// Whether the menu is kept after it has been opened the first time.
        is_cached: bool = false,
    };

    pub fn deinit(data: Data) void {
        switch (data) {
            inline else => |fields| if (@TypeOf(fields) != void) {
                const info = @typeInfo(@TypeOf(fields)).@"struct";
                inline for (info.field_names, info.field_types) |name, Field| {
                    if (Field == ?Text) if (@field(fields, name)) |text| gpa.free(text);
                }
            },
        }
    }

    pub fn clone(data: Data) Error!Data {
        var copy = data;
        switch (copy) {
            inline else => |*fields| if (@TypeOf(fields.*) != void) {
                const info = @typeInfo(@TypeOf(fields.*)).@"struct";
                inline for (info.field_names, info.field_types) |name, Field| {
                    if (Field == ?Text) if (@field(fields, name)) |text| {
                        @field(fields, name) = try gpa.dupeSentinel(u8, text, 0);
                    };
                }
            },
        }
        return copy;
    }

    /// Whether the item gets the sign for something that opens a menu.
    pub fn opensMenu(data: Data) bool {
        return switch (data) {
            .exec, .internal => false,
            else => true,
        };
    }

    /// Null if the item is not valid. The first element is its label.
    pub fn read(item: *PropList) Error!?Data {
        var i: usize = 1;
        var command = item.textAt(i) orelse return null;
        var shortcut: ?Text = null;
        if (std.mem.eql(u8, command, "SHORTCUT")) {
            shortcut = item.textAt(i + 1);
            i += 2;
            command = item.textAt(i) orelse return null;
        }
        return parse(command, item.textAt(i + 1), shortcut);
    }

    fn parse(command: Text, parameter: ?Text, shortcut: ?Text) Error!?Data {
        if (std.mem.eql(u8, command, "EXEC") or std.mem.eql(u8, command, "SHEXEC")) {
            return .{ .exec = .{ .command = try own(parameter orelse return null), .shortcut = try own(shortcut) } };
        }
        if (std.mem.eql(u8, command, "OPEN_MENU")) {
            const text = std.mem.trimStart(u8, parameter orelse return null, spaces);
            if (std.mem.startsWith(u8, text, "|")) return .{ .pipe = try parsePipe(text) };
            if (findWith(text)) |with| return try parseDirectory(text[0..with], text[with + 4 ..]);
            return .{ .external = .{ .path = try own(text) } };
        }
        if (std.mem.eql(u8, command, "OPEN_PLMENU")) {
            const text = std.mem.trimStart(u8, parameter orelse return null, spaces);
            return if (std.mem.startsWith(u8, text, "|")) .{ .plist_pipe = try parsePipe(text) } else null;
        }
        if (std.mem.eql(u8, command, "WORKSPACE_MENU")) return .workspaces;
        if (std.mem.eql(u8, command, "WINDOWS_MENU")) return .windows;

        const known: Command = for (commands, 0..) |name, i| {
            if (std.mem.eql(u8, command, name)) break @fromBackingInt(@as(u4, @intCast(i)));
        } else {
            common.warning(@src(), tr("unknown command '%s' in menu"), .{command.ptr});
            return null;
        };
        return .{ .internal = .{
            .command = if (known == .restart and parameter != null) .start_other else known,
            .parameter = try own(parameter),
            .shortcut = try own(shortcut),
        } };
    }

    /// It starts with "|", or with "||" if the menu is not kept.
    fn parsePipe(text: []const u8) Error!Pipe {
        const is_cached = !std.mem.startsWith(u8, text, "||");
        return .{ .command = try own(std.mem.trim(u8, text[if (is_cached) 1 else 2..], spaces)), .is_cached = is_cached };
    }

    fn parseDirectory(text: []const u8, command: []const u8) Error!Data {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var buffer: std.ArrayList(u8) = .empty;
        defer buffer.deinit(gpa);
        var paths: std.ArrayList([]const u8) = .empty;
        var strip_extensions = false;
        var words: base.words.Words = .{ .rest = text };
        while (words.next(&buffer)) |word| {
            if (std.mem.eql(u8, word, "-noext")) {
                strip_extensions = true;
            } else {
                try paths.append(arena, try arena.dupe(u8, word));
            }
        }
        return .{ .directory = .{
            .paths = try own(try joinPaths(arena, paths.items)),
            .command = try own(std.mem.trimStart(u8, command, spaces)),
            .strip_extensions = strip_extensions,
        } };
    }

    /// The menu of the window manager knows only quotes around a whole path.
    fn joinPaths(arena: std.mem.Allocator, paths: []const []const u8) Error![]const u8 {
        var line: std.ArrayList(u8) = .empty;
        for (paths) |path| {
            const quote = if (std.mem.findAny(u8, path, " \t") != null) "\"" else "";
            try line.print(arena, "{s}{s}{s}{s}", .{ if (line.items.len > 0) " " else "", quote, path, quote });
        }
        return line.items;
    }

    /// The item for the file. Null if something is missing.
    pub fn write(data: Data, label: Text) Error!?*PropList {
        const item: *PropList = .createArray(&.{label});
        data.writeCommand(item) catch |err| {
            item.release();
            return switch (err) {
                error.Incomplete => null,
                error.OutOfMemory => error.OutOfMemory,
            };
        };
        return item;
    }

    fn writeCommand(data: Data, item: *PropList) error{ OutOfMemory, Incomplete }!void {
        switch (data) {
            .exec => |exec| {
                const command = exec.command orelse return error.Incomplete;
                addShortcut(item, exec.shortcut);
                // Those that only a shell understands
                add(item, if (std.mem.findAny(u8, command, "&$*|><?`=;") != null) "SHEXEC" else "EXEC");
                add(item, command);
            },
            .internal => |internal| {
                addShortcut(item, internal.shortcut);
                add(item, commands[@backingInt(internal.command)]);
                if (internal.command.option() != .none) if (internal.parameter) |parameter| add(item, parameter);
            },
            .external => |external| {
                add(item, "OPEN_MENU");
                add(item, external.path orelse return error.Incomplete);
            },
            inline .pipe, .plist_pipe => |pipe, tag| {
                add(item, if (tag == .pipe) "OPEN_MENU" else "OPEN_PLMENU");
                try addJoined(item, &.{ if (pipe.is_cached) "| " else "|| ", pipe.command orelse return error.Incomplete });
            },
            .directory => |directory| {
                add(item, "OPEN_MENU");
                const paths = directory.paths orelse return error.Incomplete;
                const command = directory.command orelse return error.Incomplete;
                try addJoined(item, &.{ if (directory.strip_extensions) "-noext " else "", paths, " WITH ", command });
            },
            .workspaces => add(item, "WORKSPACE_MENU"),
            .windows => add(item, "WINDOWS_MENU"),
        }
    }
};

const spaces = &std.ascii.whitespace;

fn own(text: ?[]const u8) Error!?Text {
    return try gpa.dupeSentinel(u8, text orelse return null, 0);
}

/// Where the word is, which can also be a part of a path.
fn findWith(text: []const u8) ?usize {
    var from: usize = 0;
    while (std.mem.findPos(u8, text, from, "WITH")) |i| : (from = i + 4) {
        const starts = i == 0 or std.ascii.isWhitespace(text[i - 1]);
        if (starts and (i + 4 == text.len or std.ascii.isWhitespace(text[i + 4]))) return i;
    }
    return null;
}

fn add(array: *PropList, text: []const u8) void {
    array.add(.createString(text));
}

fn addJoined(array: *PropList, parts: []const []const u8) Error!void {
    const text = try std.mem.concat(gpa, u8, parts);
    defer gpa.free(text);
    add(array, text);
}

fn addShortcut(array: *PropList, shortcut: ?Text) void {
    const text = shortcut orelse return;
    if (text.len == 0) return;
    add(array, "SHORTCUT");
    add(array, text);
}
