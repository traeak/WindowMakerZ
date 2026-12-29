//! Which programs are installed.

const std = @import("std");
const common = @import("../common.zig");
const files = @import("base").files;
const c = common.c;
const gpa = common.gpa;

const terminals = [_][:0]const u8{
    "x-terminal-emulator", // Debian: the one that the user prefers
    "aterm",
    "eterm",
    "gnome-terminal",
    "konsole",
    "kterm",
    "mlterm",
    "rxvt",
    "mrxvt",
    "pterm",
    "xterm",
    "dtterm",
};

/// The user can choose it with a variable.
pub fn findTerminal() []const u8 {
    if (std.c.getenv("WMMENU_TERMINAL")) |terminal| return std.mem.span(terminal);
    for (terminals) |terminal| if (isInPath(terminal)) return terminal;
    return "xterm";
}

/// Looks at the first word of the command. It is up to the user which absolute paths they use,
/// and relative ones make no sense in a menu.
pub fn isInPath(command: []const u8) bool {
    if (std.mem.startsWith(u8, command, "/")) return true;
    if (command.len == 0) return false;
    const end = std.mem.findAny(u8, command, " \t") orelse command.len;
    if (std.mem.findScalar(u8, command[0..end], '/') != null) return false;

    const path = std.c.getenv("PATH") orelse return false;
    const program = gpa.dupeSentinel(u8, command[0..end], 0) catch common.oom();
    defer gpa.free(program);
    gpa.free(files.find(std.mem.span(path), program) orelse return false);
    return true;
}

pub fn isInstalled(program: []const u8) bool {
    if (!std.mem.startsWith(u8, program, "/")) return isInPath(program);
    const path = gpa.dupeSentinel(u8, program, 0) catch common.oom();
    defer gpa.free(path);
    return c.access(path, c.X_OK) == 0;
}
