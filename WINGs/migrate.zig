//! Up to version 0.96, everything was below ~/GNUstep or $WMAKER_USER_ROOT. The
//! first program that needs the configuration copies it to its new place. The
//! old files stay as they are.
//!
//! Property lists become JSON, and paths to files that get copied are changed
//! in them, in menus and in scripts.

const std = @import("std");
const common = @import("common.zig");
const proplist = @import("proplist.zig");
const append = @import("proplist").append;
const put = @import("proplist").put;
const writeFile = @import("proplist").writeFile;
const paths = @import("paths.zig");
const PropList = proplist.PropList;
const gpa = common.gpa;
const io = common.io;
const tr = common.tr;
const Dir = std.Io.Dir;
const Allocator = std.mem.Allocator;

pub const Places = struct {
    home: []const u8,
    old: [:0]const u8,
    /// Newer versions had the history in $XDG_STATE_HOME already.
    old_history: []const u8,
    config: [:0]const u8,
    state: [:0]const u8,
};

const Target = enum { config, state };

const Move = struct {
    from: []const u8,
    target: Target,
    to: []const u8 = "",
    /// Not for paths of things in this directory
    exact: bool = false,
};

const domains = [_][]const u8{ "WindowMaker", "WMGLOBAL", "WMRootMenu", "WMWindowAttributes", "WPrefs" };

/// The first one that fits is used.
const moves = moves: {
    var list: []const Move = &.{
        .{ .from = "/Library/WindowMaker/CachedPixmaps", .target = .state, .to = "/CachedPixmaps" },
        .{ .from = "/Library/WindowMaker/Screenshots", .target = .state, .to = "/Screenshots" },
        // Textures from WPrefs
        .{ .from = "/Library/WindowMaker/WPrefs", .target = .config, .to = "/Textures" },
        .{ .from = "/Library/WindowMaker", .target = .config },
        .{ .from = "/Library/Icons", .target = .config, .to = "/Icons" },
        .{ .from = "/Library/Colors", .target = .config, .to = "/Colors" },
        .{ .from = "/Defaults/WMState", .target = .state, .to = "/WMState.json" },
        .{ .from = "/Defaults", .target = .config, .exact = true },
    };
    for (domains) |name| {
        list = list ++ .{Move{ .from = "/Defaults/" ++ name, .target = .config, .to = "/" ++ name ++ ".json" }};
    }
    break :moves list[0..].*;
};

pub fn run(places: Places) void {
    if (Dir.cwd().access(io, places.config, .{})) |_| return else |e| if (e != error.FileNotFound) return;
    if (!isUsed(places.old)) return;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    if (Migration.run(arena.allocator(), places)) |_| {
        common.message(
            @src(),
            tr("copied the configuration from %s to %s; the old files are not used any more"),
            .{ places.old.ptr, places.config.ptr },
        );
    } else |e| {
        common.warning(
            @src(),
            tr("could not copy the configuration from %s to %s: %s"),
            .{ places.old.ptr, places.config.ptr, @errorName(e).ptr },
        );
    }
}

/// GNUstep has this directory, too.
fn isUsed(old: []const u8) bool {
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    for ([_][]const u8{ "Defaults/WindowMaker", "Defaults/WMRootMenu", "Library/WindowMaker" }) |name| {
        const path = std.fmt.bufPrint(&buf, "{s}/{s}", .{ old, name }) catch return false;
        if (Dir.cwd().access(io, path, .{})) |_| return true else |_| {}
    }
    return false;
}

const Migration = struct {
    arena: Allocator,
    places: Places,
    prefixes: []const Prefix,
    /// They get their names when they are complete.
    config: []const u8,
    state: []const u8,

    /// A way to write the path of the old directory.
    const Prefix = struct { old: []const u8, config: []const u8, state: []const u8 };

    fn run(arena: Allocator, places: Places) !void {
        const cwd = Dir.cwd();
        const pid = std.c.getpid();
        var m: Migration = .{
            .arena = arena,
            .places = places,
            .prefixes = try findPrefixes(arena, places),
            .config = try std.fmt.allocPrint(arena, "{s}.new.{d}", .{ places.config, pid }),
            .state = try std.fmt.allocPrint(arena, "{s}.new.{d}", .{ places.state, pid }),
        };
        defer for ([_][]const u8{ m.config, m.state }) |dir| cwd.deleteTree(io, dir) catch {};
        for ([_][]const u8{ m.config, m.state }) |dir| {
            try cwd.deleteTree(io, dir);
            try cwd.createDirPath(io, dir);
        }
        try m.copyDefaults();
        try m.copyLibrary();
        // The newer one last
        try m.copyHistory(try m.join(places.old, ".AppInfo/WindowMaker"));
        try m.copyHistory(places.old_history);

        // The configuration is last, because it tells that all is done.
        // Another program may have been faster.
        for ([_][2][]const u8{ .{ m.state, places.state }, .{ m.config, places.config } }) |names| {
            cwd.rename(names[0], cwd, names[1], io) catch |e| if (e != error.DirNotEmpty) return e;
        }
    }

    fn join(m: *const Migration, dir: []const u8, name: []const u8) ![:0]u8 {
        return std.fs.path.joinZ(m.arena, &.{ dir, name });
    }

    fn target(m: *const Migration, which: Target, name: []const u8) ![:0]u8 {
        return m.join(switch (which) {
            .config => m.config,
            .state => m.state,
        }, std.mem.trimStart(u8, name, "/"));
    }

    fn copyDefaults(m: *Migration) !void {
        const dir = try m.join(m.places.old, "Defaults");
        for (domains) |name| {
            try m.convert(try m.join(dir, name), try m.target(.config, try m.concat(name, ".json")));
        }
        for (try m.list(dir)) |name| if (paths.isState(name)) {
            try m.convert(try m.join(dir, name), try m.target(.state, try m.concat(name, ".json")));
        };
    }

    fn copyHistory(m: *Migration, dir: []const u8) !void {
        for (try m.list(dir)) |name| {
            const rest = std.mem.cutPrefix(u8, name, "History") orelse continue;
            if (rest.len > 0 and rest[0] != '.') continue;
            try m.convert(try m.join(dir, name), try m.target(.state, try m.concat(name, ".json")));
        }
    }

    fn copyLibrary(m: *Migration) !void {
        for ([_][]const u8{ "Icons", "Colors" }) |name| {
            const from = try std.fs.path.join(m.arena, &.{ m.places.old, "Library", name });
            try m.copy(from, try m.target(.config, name), false);
        }
        const dir = try m.join(m.places.old, "Library/WindowMaker");
        for (try m.list(dir)) |name| {
            const path = try m.concat("/Library/WindowMaker/", name);
            const from = try m.join(dir, name);
            for (moves) |move| {
                if (!std.mem.eql(u8, move.from, path)) continue;
                try m.copy(from, try m.target(move.target, move.to), false);
                break;
            } else {
                const pictures = std.mem.eql(u8, name, "Backgrounds") or std.mem.eql(u8, name, "Pixmaps");
                try m.copy(from, try m.target(.config, name), !pictures);
            }
        }
    }

    fn concat(m: *const Migration, a: []const u8, b: []const u8) ![]u8 {
        return std.mem.concat(m.arena, u8, &.{ a, b });
    }

    /// Empty if there is no such directory.
    fn list(m: *const Migration, path: []const u8) ![]const []const u8 {
        var names: std.ArrayList([]const u8) = .empty;
        var dir = Dir.cwd().openDir(io, path, .{ .iterate = true }) catch |e| {
            if (e != error.FileNotFound) try m.skip(path, e);
            return &.{};
        };
        defer dir.close(io);
        var entries = dir.iterate();
        while (try entries.next(io)) |entry| try names.append(m.arena, try m.arena.dupe(u8, entry.name));
        return names.items;
    }

    /// One file that may not be read is no reason to lose the others.
    fn skip(m: *const Migration, path: []const u8, e: anyerror) !void {
        common.warning(@src(), tr("could not copy %s: %s"), .{
            (try m.arena.dupeSentinel(u8, path, 0)).ptr,
            @errorName(e).ptr,
        });
    }

    /// Makes JSON of a property list.
    fn convert(m: *Migration, from: [:0]const u8, to: [:0]const u8) !void {
        const cwd = Dir.cwd();
        const stat = cwd.statFile(io, from, .{}) catch |e| {
            if (e != error.FileNotFound) try m.skip(from, e);
            return;
        };
        cwd.access(io, from, .{ .read = true }) catch |e| return m.skip(from, e);
        if (stat.size == 0) return;
        const plist = proplist.WMReadPropListFromFile(from) orelse {
            // There was a message about the syntax error
            return cwd.copyFile(from, cwd, try m.concat(to, ".broken"), io, .{});
        };
        defer plist.release();
        const moved = try m.changePaths(plist);
        defer moved.release();
        try writeFile(moved, to);
        // The history is nobody else's business
        const file = try cwd.openFile(io, to, .{});
        defer file.close(io);
        try file.setPermissions(io, stat.permissions);
    }

    /// Everything in a directory, too.
    fn copy(m: *Migration, from: []const u8, to: []const u8, has_paths: bool) !void {
        const cwd = Dir.cwd();
        const stat = cwd.statFile(io, from, .{ .follow_symlinks = false }) catch |e| {
            if (e != error.FileNotFound) try m.skip(from, e);
            return;
        };
        switch (stat.kind) {
            .directory => {
                try cwd.createDirPath(io, to);
                for (try m.list(from)) |name| try m.copy(try m.join(from, name), try m.join(to, name), has_paths);
            },
            .sym_link => {
                var buf: [Dir.max_path_bytes]u8 = undefined;
                const link = buf[0..try cwd.readLink(io, from, &buf)];
                const dir = std.fs.path.dirname(from).?;
                try cwd.symLink(io, try std.fs.path.resolve(m.arena, &.{ dir, link }), to, .{});
            },
            .file => {
                cwd.access(io, from, .{ .read = true }) catch |e| return m.skip(from, e);
                if (has_paths and stat.size < 1 << 20) {
                    const text = try cwd.readFileAlloc(io, from, m.arena, .unlimited);
                    if (std.mem.findScalar(u8, text, 0) == null) {
                        const new = try m.changeText(text);
                        if (!std.mem.eql(u8, text, new)) return cwd.writeFile(io, .{
                            .sub_path = to,
                            .data = new,
                            .flags = .{ .permissions = stat.permissions },
                        });
                    }
                }
                try cwd.copyFile(from, cwd, to, io, .{});
            },
            else => {},
        }
    }

    fn changePaths(m: *Migration, plist: *PropList) !*PropList {
        switch (plist.value) {
            .string => |string| return .createString(try m.changeText(string)),
            .data => return plist.retain(),
            .array => |array| {
                const new: *PropList = .create(.{ .array = .empty });
                for (array.items) |item| append(&new.value.array, try m.changePaths(item));
                return new;
            },
            .dictionary => |dictionary| {
                const new: *PropList = .create(.{ .dictionary = .empty });
                for (dictionary.keys(), dictionary.values()) |key, value| {
                    put(&new.value.dictionary, key.retain(), try m.changePaths(value));
                }
                return new;
            },
        }
    }

    fn changeText(m: *const Migration, text: []const u8) ![]const u8 {
        var new: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        next: while (i < text.len) {
            if (i == 0 or !isNameChar(text[i - 1])) for (m.prefixes) |prefix| {
                const rest = std.mem.cutPrefix(u8, text[i..], prefix.old) orelse continue;
                for (moves) |move| {
                    const after = std.mem.cutPrefix(u8, rest, move.from) orelse continue;
                    if (after.len > 0 and isNameChar(after[0])) continue;
                    if (move.exact and after.len > 1 and after[0] == '/' and isNameChar(after[1])) continue;
                    try new.appendSlice(m.arena, switch (move.target) {
                        .config => prefix.config,
                        .state => prefix.state,
                    });
                    try new.appendSlice(m.arena, move.to);
                    i = text.len - after.len;
                    continue :next;
                }
            };
            try new.append(m.arena, text[i]);
            i += 1;
        }
        return new.items;
    }

    fn isNameChar(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '_' or c == '-' or c == '.' or c >= 0x80;
    }

    fn findPrefixes(arena: Allocator, places: Places) ![]const Prefix {
        var prefixes: std.ArrayList(Prefix) = .empty;
        const home = std.mem.trimEnd(u8, places.home, "/");
        const absolute: Prefix = .{ .old = places.old, .config = places.config, .state = places.state };
        try prefixes.append(arena, absolute);
        // Macro of wmaker
        try prefixes.append(arena, .{
            .old = "#usergnusteppath#",
            .config = "$XDG_CONFIG_HOME/windowmaker",
            .state = "$XDG_STATE_HOME/windowmaker",
        });
        for ([_][]const u8{ "$WMAKER_USER_ROOT", "${WMAKER_USER_ROOT}", "$(WMAKER_USER_ROOT)" }) |variable| {
            try prefixes.append(arena, .{ .old = variable, .config = places.config, .state = places.state });
        }
        const old = relative(places.old, home) orelse return prefixes.items;
        for ([_][]const u8{ "~", "$HOME", "${HOME}", "$(HOME)" }) |variable| {
            var prefix = absolute;
            prefix.old = try std.mem.concat(arena, u8, &.{ variable, old });
            if (relative(places.config, home)) |path| prefix.config = try std.mem.concat(arena, u8, &.{ variable, path });
            if (relative(places.state, home)) |path| prefix.state = try std.mem.concat(arena, u8, &.{ variable, path });
            try prefixes.append(arena, prefix);
        }
        return prefixes.items;
    }

    /// With a slash at the beginning.
    fn relative(path: []const u8, home: []const u8) ?[]const u8 {
        const rest = std.mem.cutPrefix(u8, path, home) orelse return null;
        return if (std.mem.startsWith(u8, rest, "/")) rest else null;
    }
};

const testing = std.testing;

fn expectChanged(places: Places, expected: []const u8, text: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const m: Migration = .{
        .arena = arena.allocator(),
        .places = places,
        .prefixes = try Migration.findPrefixes(arena.allocator(), places),
        .config = "",
        .state = "",
    };
    try testing.expectEqualStrings(expected, try m.changeText(text));
}

test "change paths" {
    const places: Places = .{
        .home = "/home/me",
        .old = "/home/me/GNUstep",
        .old_history = "/home/me/.local/state/WindowMaker",
        .config = "/home/me/.config/windowmaker",
        .state = "/var/me/windowmaker",
    };
    for ([_][2][]const u8{
        .{ "/home/me/.config/windowmaker/Pixmaps", "/home/me/GNUstep/Library/WindowMaker/Pixmaps" },
        .{ "/var/me/windowmaker/CachedPixmaps/a.b.xpm", "/home/me/GNUstep/Library/WindowMaker/CachedPixmaps/a.b.xpm" },
        .{ "/home/me/.config/windowmaker/CachedPixmaps2", "/home/me/GNUstep/Library/WindowMaker/CachedPixmaps2" },
        .{
            "-noext /x $HOME/.config/windowmaker/Themes WITH setstyle",
            "-noext /x $HOME/GNUstep/Library/WindowMaker/Themes WITH setstyle",
        },
        .{ "x $(HOME)/.config/windowmaker/IconSets/\"%a(Name)\"", "x $(HOME)/GNUstep/Library/WindowMaker/IconSets/\"%a(Name)\"" },
        .{ "~/.config/windowmaker/Icons:~/.config/windowmaker", "~/GNUstep/Library/Icons:~/GNUstep/Library/WindowMaker" },
        .{ "$XDG_CONFIG_HOME/windowmaker/menu", "#usergnusteppath#/Library/WindowMaker/menu" },
        .{ "vi ~/.config/windowmaker/WindowMaker.json", "vi ~/GNUstep/Defaults/WindowMaker" },
        .{ "/var/me/windowmaker/WMState.json", "~/GNUstep/Defaults/WMState" },
        .{ "~/.config/windowmaker/Textures/x", "~/GNUstep/Library/WindowMaker/WPrefs/x" },
        .{ "cd ~/.config/windowmaker/; ls", "cd ~/GNUstep/Defaults/; ls" },
    }) |texts| try expectChanged(places, texts[0], texts[1]);
    // These are not copied, or something else
    for ([_][]const u8{
        "",
        "~/GNUstep/Library/WindowMakerX",
        "~/GNUstep/Defaults/Other",
        "~/GNUstep/Library/Sounds",
        "/mnt/home/me/GNUstep/Library/WindowMaker",
        "/home/you/GNUstep/Library/WindowMaker",
        "/usr/lib/GNUstep/Applications",
    }) |text| try expectChanged(places, text, text);
}

test "copy everything" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var buf: [Dir.max_path_bytes]u8 = undefined;
    const home = buf[0..try tmp.dir.realPath(io, &buf)];

    for ([_][]const u8{
        "GNUstep/Defaults",
        "GNUstep/.AppInfo/WindowMaker",
        "GNUstep/Library/WindowMaker/CachedPixmaps",
        "GNUstep/Library/WindowMaker/WPrefs",
        "GNUstep/Library/WindowMaker/Themes/Mine.themed",
        "GNUstep/Library/Icons",
        "state/WindowMaker",
    }) |dir| try tmp.dir.createDirPath(io, dir);
    const attributes = try std.fmt.allocPrint(
        arena,
        "{{a.A = {{Icon = \"{s}/GNUstep/Library/WindowMaker/CachedPixmaps/a.A.xpm\"; NoTitlebar = YES;}};}}",
        .{home},
    );
    for ([_][2][]const u8{
        .{ "GNUstep/Defaults/WindowMaker", "{IconPath = (\"~/GNUstep/Library/Icons\");}" },
        .{ "GNUstep/Defaults/WMWindowAttributes", attributes },
        .{ "GNUstep/Defaults/WMRootMenu", "(broken" },
        .{ "GNUstep/Defaults/WMState.1", "{}" },
        .{ "GNUstep/Defaults/WMState.AcKQtW", "{}" },
        .{ "GNUstep/Defaults/Other", "{}" },
        .{ "GNUstep/.AppInfo/WindowMaker/History", "(old)" },
        .{ "GNUstep/.AppInfo/WindowMaker/History.x", "(x)" },
        .{ "state/WindowMaker/History", "(new)" },
        .{ "GNUstep/Library/WindowMaker/CachedPixmaps/a.A.xpm", "~/GNUstep/Library/WindowMaker" },
        .{ "GNUstep/Library/WindowMaker/WPrefs/x", "x" },
        .{ "GNUstep/Library/WindowMaker/Themes/Mine.themed/style", "{a = \"$HOME/GNUstep/Library/WindowMaker/b\";}" },
    }) |file| try tmp.dir.writeFile(io, .{ .sub_path = file[0], .data = file[1] });
    try tmp.dir.writeFile(io, .{
        .sub_path = "GNUstep/Library/WindowMaker/autostart",
        .data = "#!/bin/sh\nxsetroot -bitmap ~/GNUstep/Library/WindowMaker/x\n",
        .flags = .{ .permissions = .fromMode(0o700) },
    });
    try tmp.dir.symLink(io, "../Icons/x", "GNUstep/Library/WindowMaker/link", .{});

    const places: Places = .{
        .home = home,
        .old = try std.fs.path.joinZ(arena, &.{ home, "GNUstep" }),
        .old_history = try std.fs.path.join(arena, &.{ home, "state/WindowMaker" }),
        .config = try std.fs.path.joinZ(arena, &.{ home, ".config/windowmaker" }),
        .state = try std.fs.path.joinZ(arena, &.{ home, "state/windowmaker" }),
    };
    run(places);

    const icon = try std.fmt.allocPrint(
        arena,
        "{{\n  \"a.A\": {{\n    \"Icon\": \"{s}/state/windowmaker/CachedPixmaps/a.A.xpm\",\n    \"NoTitlebar\": true\n  }}\n}}\n",
        .{home},
    );
    for ([_][2][]const u8{
        .{ ".config/windowmaker/WindowMaker.json", "{\n  \"IconPath\": [\"~/.config/windowmaker/Icons\"]\n}\n" },
        .{ ".config/windowmaker/WMWindowAttributes.json", icon },
        .{ ".config/windowmaker/WMRootMenu.json.broken", "(broken" },
        .{ ".config/windowmaker/Textures/x", "x" },
        .{ ".config/windowmaker/Themes/Mine.themed/style", "{a = \"$HOME/.config/windowmaker/b\";}" },
        .{ ".config/windowmaker/autostart", "#!/bin/sh\nxsetroot -bitmap ~/.config/windowmaker/x\n" },
        .{ "state/windowmaker/WMState.1.json", "{}\n" },
        .{ "state/windowmaker/History.json", "[\"new\"]\n" },
        .{ "state/windowmaker/History.x.json", "[\"x\"]\n" },
        .{ "state/windowmaker/CachedPixmaps/a.A.xpm", "~/GNUstep/Library/WindowMaker" },
        .{ "GNUstep/Defaults/WindowMaker", "{IconPath = (\"~/GNUstep/Library/Icons\");}" },
    }) |file| {
        const text = tmp.dir.readFileAlloc(io, file[0], arena, .unlimited) catch |e| {
            std.debug.print("{s}: {t}\n", .{ file[0], e });
            return e;
        };
        try testing.expectEqualStrings(file[1], text);
    }
    const mode = (try tmp.dir.statFile(io, ".config/windowmaker/autostart", .{})).permissions.toMode();
    try testing.expectEqual(0o700, mode & 0o777);
    var link: [Dir.max_path_bytes]u8 = undefined;
    const link_len = try tmp.dir.readLink(io, ".config/windowmaker/link", &link);
    try testing.expectEqualStrings(try std.fs.path.join(arena, &.{ home, "GNUstep/Library/Icons/x" }), link[0..link_len]);

    // Nothing else, and nothing temporary
    try expectCount(tmp.dir, ".config", 1);
    try expectCount(tmp.dir, ".config/windowmaker", 8);
    try expectCount(tmp.dir, "state", 2);
    try expectCount(tmp.dir, "state/windowmaker", 4);

    // It happens only once
    try tmp.dir.writeFile(io, .{ .sub_path = ".config/windowmaker/WindowMaker.json", .data = "{}" });
    run(places);
    try testing.expectEqualStrings("{}", try tmp.dir.readFileAlloc(io, ".config/windowmaker/WindowMaker.json", arena, .unlimited));
}

fn expectCount(dir: Dir, path: []const u8, expected: usize) !void {
    var opened = try dir.openDir(io, path, .{ .iterate = true });
    defer opened.close(io);
    var entries = opened.iterate();
    var count: usize = 0;
    while (try entries.next(io)) |_| count += 1;
    try testing.expectEqual(expected, count);
}
