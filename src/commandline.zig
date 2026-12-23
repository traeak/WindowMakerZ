//! Help for typing commands: those from before, and the names of programs and
//! files.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const paint = @import("paint.zig");
const Dir = std.Io.Dir;

const io = std.Io.Threaded.global_single_threaded.io();

/// The newest one is the first.
pub const History = struct {
    path: [:0]const u8,
    lines: std.ArrayList([]const u8) = .empty,
    /// 0 is what the user has typed.
    place: usize = 0,
    typed: []const u8 = "",
    arena: std.heap.ArenaAllocator,

    pub fn load(name: []const u8) error{OutOfMemory}!History {
        var history: History = .{ .path = "", .arena = .init(gpa) };
        errdefer history.deinit();
        const path = .{ paint.textOf(c.wuserstatepath()), if (name.len > 0) "." else "", name };
        history.path = try std.fmt.allocPrintSentinel(history.arena.allocator(), "{s}/History{s}{s}.json", path, 0);
        const list = c.WMReadPropListFromFile(history.path) orelse return history;
        defer c.WMReleasePropList(list);
        if (c.WMIsPLArray(list) == 0) return history;
        for (0..@intCast(c.WMGetPropListItemCount(list))) |i| {
            const item = c.WMGetFromPLArray(list, @intCast(i));
            if (c.WMIsPLString(item) != 0) try history.add(paint.textOf(c.WMGetFromPLString(item)));
        }
        return history;
    }

    pub fn deinit(history: *History) void {
        history.arena.deinit();
    }

    fn add(history: *History, line: []const u8) error{OutOfMemory}!void {
        if (line.len == 0 or history.lines.items.len >= @max(0, c.wPreferences.history_lines)) return;
        for (history.lines.items) |other| if (std.mem.eql(u8, line, other)) return;
        const allocator = history.arena.allocator();
        try history.lines.append(allocator, try allocator.dupe(u8, line));
    }

    pub fn older(history: *History, now: []const u8) error{OutOfMemory}!?[]const u8 {
        if (history.place == history.lines.items.len) return null;
        if (history.place == 0) history.typed = try history.arena.allocator().dupe(u8, now);
        history.place += 1;
        return history.lines.items[history.place - 1];
    }

    pub fn newer(history: *History) ?[]const u8 {
        if (history.place == 0) return null;
        history.place -= 1;
        return if (history.place == 0) history.typed else history.lines.items[history.place - 1];
    }

    pub fn save(history: *History, line: []const u8) error{OutOfMemory}!void {
        const old = history.lines;
        history.lines = .empty;
        try history.add(line);
        for (old.items) |other| try history.add(other);
        const list = c.WMCreatePLArray(null);
        defer c.WMReleasePropList(list);
        for (history.lines.items) |entry| {
            const string = c.WMCreatePLString(try history.arena.allocator().dupeSentinel(u8, entry, 0));
            c.WMAddToPLArray(list, string);
            c.WMReleasePropList(string);
        }
        _ = c.WMWritePropListToFile(list, history.path);
    }
};

/// Goes through what the word before the cursor could become.
pub const Completion = struct {
    arena: std.heap.ArenaAllocator,
    before: []const u8,
    after: []const u8,
    /// What to add to it.
    ends: std.ArrayList([]const u8) = .empty,
    /// 0 is the text as it was.
    place: usize = 0,

    pub fn init(text: []const u8, cursor: usize) error{OutOfMemory}!Completion {
        var completion: Completion = .{ .arena = .init(gpa), .before = "", .after = "" };
        errdefer completion.deinit();
        completion.before = try completion.arena.allocator().dupe(u8, text[0..cursor]);
        completion.after = try completion.arena.allocator().dupe(u8, text[cursor..]);
        try completion.find();
        std.mem.sort([]const u8, completion.ends.items, {}, lessThan);
        return completion;
    }

    pub fn deinit(completion: *Completion) void {
        completion.arena.deinit();
    }

    pub const Result = struct { text: []const u8, cursor: usize };

    pub fn next(completion: *Completion) error{OutOfMemory}!Result {
        completion.place = if (completion.place == completion.ends.items.len) 0 else completion.place + 1;
        const end = if (completion.place == 0) "" else completion.ends.items[completion.place - 1];
        const text = try std.mem.concat(completion.arena.allocator(), u8, &.{ completion.before, end, completion.after });
        return .{ .text = text, .cursor = completion.before.len + end.len };
    }

    fn lessThan(_: void, a: []const u8, b: []const u8) bool {
        return std.mem.order(u8, a, b) == .lt;
    }

    const Wanted = enum { files, programs };

    fn find(completion: *Completion) error{OutOfMemory}!void {
        const line = std.mem.trimStart(u8, completion.before, " ");
        const space = std.mem.findScalarLast(u8, line, ' ');
        const word = if (space) |place| line[place + 1 ..] else line;
        if (std.mem.findScalarLast(u8, word, '/')) |slash| {
            const directory = word[0 .. slash + 1];
            const home = if (std.mem.startsWith(u8, directory, "~/")) std.c.getenv("HOME") else null;
            const path = if (home) |value|
                try std.mem.concat(completion.arena.allocator(), u8, &.{ std.mem.span(value), directory[1..] })
            else
                directory;
            try completion.scan(path, word[slash + 1 ..], .files);
        } else if (std.mem.startsWith(u8, word, "~")) {
            if (word.len == 1) try completion.ends.append(completion.arena.allocator(), "/");
        } else if (space == null) {
            var directories = std.mem.splitScalar(u8, paint.textOf(std.c.getenv("PATH")), ':');
            while (directories.next()) |directory| if (directory.len > 0) try completion.scan(directory, word, .programs);
        }
    }

    fn scan(completion: *Completion, path: []const u8, start: []const u8, wanted: Wanted) error{OutOfMemory}!void {
        const allocator = completion.arena.allocator();
        const directory = Dir.cwd().openDir(io, path, .{ .iterate = true }) catch return;
        defer directory.close(io);
        var entries = directory.iterate();
        while (entries.next(io) catch null) |entry| {
            if (entry.name.len <= start.len or !std.mem.startsWith(u8, entry.name, start)) continue;
            const stat = directory.statFile(io, entry.name, .{}) catch continue;
            const is_directory = stat.kind == .directory;
            if (wanted == .programs and (is_directory or stat.permissions.toMode() & 0o111 == 0)) continue;
            const end = try std.mem.concat(allocator, u8, &.{ entry.name[start.len..], if (is_directory) "/" else "" });
            const known = for (completion.ends.items) |other| {
                if (std.mem.eql(u8, other, end)) break true;
            } else false;
            if (!known) try completion.ends.append(allocator, end);
        }
    }
};
