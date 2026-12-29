//! Changes a value of the settings.

const std = @import("std");
const paths = @import("base").paths;
const plist = @import("plist.zig");
const proplist = @import("base").proplist;
const c = @import("common.zig").c;
const Command = @import("command.zig").Command;

const command: Command = .{
    .usage = "[OPTIONS] <domain> <key> <value>",
    .help =
    \\Write <value> for <key> in <domain>'s database
    \\
    \\  -h, --help        display this help message
    \\  -v, --version     output version information and exit
    ,
};

pub export fn main(count: c_int, arguments: [*][*:0]u8) c_int {
    const program = arguments[0];
    const domain, const key, const text = command.only(arguments[0..@intCast(count)], 3).*;
    const value = plist.parse(text) orelse {
        _ = c.printf("%s: syntax error in value \"%s\"", program, text);
        return 1;
    };

    const path = paths.ofDomain(std.mem.span(domain)).ptr;
    const settings = plist.read(path) orelse new: {
        // It may have a mistake that can be corrected
        if (!isEmpty(path)) {
            _ = c.fprintf(c.stderr, "%s: could not read \"%s\", so it is not changed\n", program, path);
            return 1;
        }
        break :new plist.newDictionary();
    };
    if (settings.value != .dictionary) {
        _ = c.fprintf(c.stderr, "%s: \"%s\" is not a dictionary\n", program, path);
        return 1;
    }
    settings.set(std.mem.span(key), value);
    return @intFromBool(!proplist.saveFile(settings, path));
}

/// Or does not exist
fn isEmpty(path: [*:0]const u8) bool {
    var status: c.struct_stat = undefined;
    return c.stat(path, &status) != 0 or status.st_size <= 0;
}
