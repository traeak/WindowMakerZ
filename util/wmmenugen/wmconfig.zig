//! The files of wmconfig, the old menu generator of Red Hat. Their lines have a program, a
//! property and its value:
//!
//!   xterm name "XTerm"
//!   xterm exec "xterm -ls &"
//!   xterm group "Utilities/Shells"

const std = @import("std");
const lines_file = @import("lines.zig");
const programs = @import("programs.zig");
const Menu = @import("menu.zig").Menu;
const Program = @import("menu.zig").Program;
const Allocator = std.mem.Allocator;

pub fn read(menu: *Menu, arena: Allocator, text: []const u8) Allocator.Error!void {
    var label: ?[]const u8 = null;
    var entry: Entry = .{};
    var lines: lines_file.Lines = .of(text);
    while (lines.next()) |line| {
        const parts: Parts = .of(line);
        if (!std.mem.eql(u8, label orelse parts.label, parts.label)) {
            if (entry.program()) |program| try menu.add(arena, program);
            entry = .{};
        }
        label = parts.label;
        switch (std.meta.stringToEnum(Key, parts.key) orelse continue) {
            .name => entry.name = parts.value,
            .exec => entry.exec = parts.value,
            .group => entry.group = parts.value,
            .restart => entry.restart = parts.value,
            .terminal => entry.needs_terminal = true,
        }
    }
    if (entry.program()) |program| try menu.add(arena, program);
}

const Key = enum { name, exec, group, restart, terminal };

const Parts = struct {
    label: []const u8,
    key: []const u8,
    /// Empty without quotes
    value: []const u8,

    fn of(line: []const u8) Parts {
        const label = lines_file.firstWord(line);
        const after_label = lines_file.skipBlanks(line[label.len..]);
        const key = lines_file.firstWord(after_label);
        var quoted = std.mem.splitScalar(u8, after_label[key.len..], '"');
        _ = quoted.first();
        return .{ .label = label, .key = key, .value = quoted.next() orelse "" };
    }
};

const Entry = struct {
    name: ?[]const u8 = null,
    exec: []const u8 = "",
    group: []const u8 = "",
    restart: ?[]const u8 = null,
    needs_terminal: bool = false,

    /// Nothing if it is not installed.
    fn program(entry: Entry) ?Program {
        if (!programs.isInPath(entry.exec)) return null;
        // They often end with an ampersand, which we don't need
        const command = entry.exec[0..@max(std.mem.trimEnd(u8, entry.exec, " \t\r\x0b\x0c&").len, 1)];
        return .{
            .name = entry.name orelse command[0 .. std.mem.findScalar(u8, command, ' ') orelse command.len],
            .command = command,
            .menu = entry.group,
            .kind = entry.kind(),
        };
    }

    fn kind(entry: Entry) Program.Kind {
        const restart = entry.restart orelse return if (entry.needs_terminal) .start_in_terminal else .start;
        if (std.mem.eql(u8, restart, "restart")) return .restart;
        return if (std.mem.eql(u8, restart, "quit")) .quit else .restart_other;
    }
};

fn expectParts(line: []const u8, label: []const u8, key: []const u8, value: []const u8) !void {
    const parts: Parts = .of(line);
    try std.testing.expectEqualStrings(label, parts.label);
    try std.testing.expectEqualStrings(key, parts.key);
    try std.testing.expectEqualStrings(value, parts.value);
}

test Parts {
    try expectParts("xterm exec \"xterm -ls &\" # x", "xterm", "exec", "xterm -ls &");
    try expectParts("xterm\t exec  xterm", "xterm", "exec", "");
    try expectParts("xterm exec \"xterm", "xterm", "exec", "xterm");
    try expectParts("xterm exec", "xterm", "exec", "");
    try expectParts("xterm", "xterm", "", "");
}
