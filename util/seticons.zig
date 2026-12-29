//! Takes over the icons of a set of icons.

const paths = @import("base").paths;
const plist = @import("plist.zig");
const proplist = @import("base").proplist;
const c = @import("common.zig").c;
const Command = @import("command.zig").Command;

const command: Command = .{
    .usage = "[-h] [-v] file",
    .help =
    \\Reads icon configuration from FILE and updates Window Maker.
    \\
    \\  -h, --help     display this help and exit
    \\  -v, --version  output version information and exit
    ,
};

pub export fn main(count: c_int, arguments: [*][*:0]u8) c_int {
    const program = arguments[0];
    const file = command.only(arguments[0..@intCast(count)], 1)[0];
    const path = paths.ofDomain("WMWindowAttributes").ptr;
    const windows = plist.read(path) orelse {
        _ = c.printf("%s: could not load WindowMaker configuration file \"%s\".\n", program, path);
        return 1;
    };
    const icons = plist.read(file) orelse {
        _ = c.printf("%s: could not load icon set file \"%s\".\n", program, file);
        return 1;
    };
    if (windows.value != .dictionary) return refuse(program, path);
    if (icons.value != .dictionary) return refuse(program, file);

    const known = windows.dict().?;
    const new = icons.value.dictionary;
    for (new.keys(), new.values()) |name, icon| {
        if (icon.value != .dictionary) continue;
        if (known.get(name)) |attributes| {
            // Does nothing if that is no dictionary
            attributes.merge(icon, true);
        } else proplist.put(known, name.retain(), icon.retain());
    }
    return plist.write(windows, path, program);
}

fn refuse(program: [*:0]const u8, path: [*:0]const u8) c_int {
    _ = c.printf("%s: \"%s\" is not a dictionary\n", program, path);
    return 1;
}
