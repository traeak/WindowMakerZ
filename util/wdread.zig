//! Prints a value of the settings.

const std = @import("std");
const paths = @import("base").paths;
const plist = @import("plist.zig");
const c = @import("common.zig").c;
const Command = @import("command.zig").Command;

const command: Command = .{
    .usage = "[OPTIONS] <domain> <key>",
    .help =
    \\Read <key> from <domain>'s database
    \\
    \\  -h, --help              display this help message
    \\  -v, --version           output version information and exit
    ,
};

pub export fn main(count: c_int, arguments: [*][*:0]u8) c_int {
    const domain, const key = command.only(arguments[0..@intCast(count)], 2).*;
    const settings = plist.read(paths.ofDomain(std.mem.span(domain))) orelse return 1;
    const value = settings.get(std.mem.span(key)) orelse return 2;
    plist.print(value);
    return 0;
}
