//! Makes a set of icons from those that the windows have now.

const paths = @import("base").paths;
const plist = @import("plist.zig");
const proplist = @import("base").proplist;
const c = @import("common.zig").c;
const Command = @import("command.zig").Command;

const command: Command = .{
    .usage = "[-h] [-v] [file]",
    .help =
    \\Retrieves program icon configuration and output to FILE or to stdout
    \\
    \\  -h, --help     display this help and exit
    \\  -v, --version  output version information and exit
    ,
};

pub export fn main(count: c_int, all: [*][*:0]u8) c_int {
    const arguments = all[0..@intCast(count)];
    const program = arguments[0];
    while (command.next(arguments)) |_| {}
    const rest = Command.rest(arguments);

    const path = paths.ofDomain("WMWindowAttributes").ptr;
    const windows = plist.read(path) orelse {
        _ = c.printf("%s: could not load WindowMaker configuration file \"%s\".\n", program, path);
        return 1;
    };
    if (windows.value != .dictionary) {
        _ = c.printf("%s: \"%s\" is not a dictionary\n", program, path);
        return 1;
    }

    const icons = plist.newDictionary();
    const entries = windows.value.dictionary;
    for (entries.keys(), entries.values()) |name, attributes| {
        const icon = attributes.get("Icon") orelse continue;
        const only_icon = plist.newDictionary();
        only_icon.set("Icon", icon);
        proplist.put(icons.dict().?, name.retain(), only_icon);
    }
    if (rest.len == 1) return plist.writeNamed(icons, rest[0], program);
    plist.print(icons);
    return 0;
}
