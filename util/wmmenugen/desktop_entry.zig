//! The files of the freedesktop.org standard, with the extension .desktop:
//! https://specifications.freedesktop.org/desktop-entry-spec/latest/

const std = @import("std");
const common = @import("../common.zig");
const lines_file = @import("lines.zig");
const programs = @import("programs.zig");
const Locale = @import("locale.zig").Locale;
const Menu = @import("menu.zig").Menu;
const Program = @import("menu.zig").Program;
const N_ = common.N_;
const Allocator = std.mem.Allocator;
const Error = Allocator.Error;

pub fn read(menu: *Menu, arena: Allocator, text: []const u8) Error!void {
    const user: Locale = .current();
    // Nothing outside of a group, and for those that should not be in the menu
    var current: ?Entry = null;
    var lines: lines_file.Lines = .of(text);
    while (lines.next()) |line| {
        if (std.mem.eql(u8, line, "[Desktop Entry]")) {
            if (current) |entry| try entry.addTo(menu, arena);
            current = .{};
        } else if (current) |*entry| {
            // The other groups are for actions of the same program
            if (line[0] == '[') break;
            if (!try entry.set(arena, user, line)) current = null;
        }
    }
    if (current) |entry| try entry.addTo(menu, arena);
}

const Key = enum { Type, Name, NoDisplay, Hidden, TryExec, Exec, Terminal, Categories };

const Entry = struct {
    name: ?[]const u8 = null,
    match: Locale.Match = .default,
    try_exec: ?[]const u8 = null,
    exec: ?[]const u8 = null,
    category: ?[]const u8 = null,
    needs_terminal: bool = false,

    /// Returns whether the program should be in the menu.
    fn set(entry: *Entry, arena: Allocator, user: Locale, line: []const u8) Error!bool {
        const left, const right = std.mem.cutScalar(u8, line, '=') orelse return true;
        const key = std.meta.stringToEnum(Key, left[0 .. std.mem.findAny(u8, left, " \t\r\x0b\x0c[") orelse left.len]) orelse return true;
        const raw = lines_file.skipBlanks(right);
        if (key == .Name) {
            entry.setName(user, localeOf(left), raw);
            return true;
        }
        const value = try unescaped(arena, raw);
        const is_true = std.mem.eql(u8, value, "true");
        switch (key) {
            .Type => return std.mem.eql(u8, value, "Application"),
            .NoDisplay, .Hidden => return !is_true,
            .TryExec => entry.try_exec = value,
            .Exec => entry.exec = value,
            .Terminal => entry.needs_terminal = entry.needs_terminal or is_true,
            .Categories => entry.category = categoryOf(value),
            .Name => unreachable,
        }
        return true;
    }

    fn setName(entry: *Entry, user: Locale, locale: ?[]const u8, name: []const u8) void {
        const match = if (locale) |found| user.match(.parse(found)) orelse return else .default;
        const is_better = entry.name == null or match == .all or @backingInt(match) > @backingInt(entry.match);
        if (!is_better) return;
        entry.name = name;
        entry.match = match;
    }

    fn addTo(entry: Entry, menu: *Menu, arena: Allocator) Error!void {
        if (entry.try_exec) |program| if (program.len > 0 and !programs.isInstalled(program)) return;
        const start = entry.exec orelse entry.try_exec orelse return;
        try menu.add(arena, .{
            .name = entry.name orelse start[0 .. std.mem.findScalar(u8, start, ' ') orelse start.len],
            .command = if (entry.exec) |exec| try commandOf(arena, exec) orelse return else start,
            .menu = entry.category orelse std.mem.span(common.tr("Other")),
            .kind = if (entry.needs_terminal) .start_in_terminal else .start,
        });
    }
};

/// Of a key like Name[de].
fn localeOf(key: []const u8) ?[]const u8 {
    const start = (std.mem.findScalarLast(u8, key, '[') orelse return null) + 1;
    const end = std.mem.findScalarLast(u8, key, ']') orelse return null;
    return if (end > start) key[start..end] else null;
}

fn unescaped(arena: Allocator, value: []const u8) Error![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < value.len) : (i += 1) {
        if (value[i] != '\\') {
            try text.append(arena, value[i]);
            continue;
        }
        i += 1;
        if (i == value.len) break;
        try text.append(arena, switch (value[i]) {
            's' => ' ',
            'n' => '\n',
            't' => '\t',
            'r' => '\r',
            '\\' => '\\',
            else => continue,
        });
    }
    return text.items;
}

/// For the shell. Returns nothing if it is wrong. Leaves out codes like %f: we have no files for
/// the program. What is quoted stays, because the shell has the same rules for it.
fn commandOf(arena: Allocator, exec: []const u8) Error!?[]const u8 {
    var text: std.ArrayList(u8) = .empty;
    var is_quoted = false;
    var i: usize = 0;
    while (i < exec.len) : (i += 1) {
        const char = exec[i];
        if (char == '"') is_quoted = !is_quoted;
        if (is_quoted and char == '\\') {
            i += 1;
            if (i == exec.len or std.mem.findScalar(u8, "\"`$\\", exec[i]) == null) return null;
            try text.appendSlice(arena, exec[i - 1 ..][0..2]);
        } else if (!is_quoted and char == '%') {
            i += 1;
            if (i == exec.len) break;
            if (exec[i] == '%') {
                try text.append(arena, '%');
            } else if (std.mem.findScalar(u8, "fFuUdDnNickvm", exec[i]) == null) return null;
        } else try text.append(arena, char);
    }
    if (is_quoted) return null;
    return std.mem.trimEnd(u8, text.items, " \t\n\r\x0b\x0c");
}

const categories = std.StaticStringMap([:0]const u8).initComptime(.{
    .{ "AudioVideo", N_("Audio & Video") },
    .{ "Audio", N_("Audio") },
    .{ "Video", N_("Video") },
    .{ "Development", N_("Development") },
    .{ "Education", N_("Education") },
    .{ "Game", N_("Game") },
    .{ "Graphics", N_("Graphics") },
    .{ "Network", N_("Network") },
    .{ "Office", N_("Office") },
    .{ "Science", N_("Science") },
    .{ "Settings", N_("Settings") },
    .{ "System", N_("System") },
    .{ "Utility", N_("Utility") },
    .{ "Screensaver", N_("Screensaver") },
    .{ "TrayIcon", N_("Tray Icon") },
    .{ "Applet", N_("Applet") },
    .{ "Shell", N_("Shell") },
});

/// The first one that we know is the submenu. Without any, it is in the menu itself.
fn categoryOf(list: []const u8) []const u8 {
    if (list.len == 0) return "";
    var names = std.mem.tokenizeScalar(u8, list, ';');
    while (names.next()) |name| if (categories.get(name)) |category| return std.mem.span(common.tr(category));
    return std.mem.span(common.tr("Other"));
}

test commandOf {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { []const u8, ?[]const u8 }{
        .{ "foo --bar", "foo --bar" },
        .{ "foo %U", "foo" },
        .{ "foo %f 100%% x", "foo  100% x" },
        .{ "foo %z", null },
        .{ "foo %", "foo" },
        .{ "sh -c \"a \\\"b\\\" %u\" %u", "sh -c \"a \\\"b\\\" %u\"" },
        .{ "foo \"a", null },
        .{ "foo \"a\\", null },
        .{ "foo \"\\b\"", null },
        .{ "foo \\b", "foo \\b" },
        .{ "%u", "" },
    };
    for (cases) |case| {
        const exec, const wanted = case;
        const found = try commandOf(arena, exec);
        if (wanted) |text| try std.testing.expectEqualStrings(text, found.?) else try std.testing.expectEqual(null, found);
    }
}

test unescaped {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings("a b\\c", try unescaped(arena.allocator(), "a\\sb\\\\c\\q\\"));
}

test localeOf {
    try std.testing.expectEqualStrings("de_AT", localeOf("Name[de_AT] ").?);
    for ([_][]const u8{ "Name", "Name[]", "Name[de", "Name]de[" }) |key| try std.testing.expectEqual(null, localeOf(key));
}
