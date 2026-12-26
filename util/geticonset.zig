//! Makes a set of icons from those that the windows have now.

const plist = @import("plist.zig");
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

    const path = c.wdefaultspathfordomain("WMWindowAttributes");
    const windows = c.WMReadPropListFromFile(path) orelse {
        _ = c.printf("%s: could not load WindowMaker configuration file \"%s\".\n", program, path);
        return 1;
    };
    if (!plist.isDictionary(windows)) {
        _ = c.printf("%s: \"%s\" is not a dictionary\n", program, path);
        return 1;
    }

    const icons = plist.newDictionary();
    var names: plist.Keys = .of(windows);
    defer names.deinit();
    while (names.next()) |name| {
        const attributes = c.WMGetFromPLDictionary(windows, name) orelse continue;
        const icon = plist.get(attributes, "Icon") orelse continue;
        const only_icon = plist.newDictionary();
        defer c.WMReleasePropList(only_icon);
        plist.put(only_icon, "Icon", icon);
        c.WMPutInPLDictionary(icons, name, only_icon);
    }
    if (rest.len == 1) return plist.writeNamed(icons, rest[0], program);
    _ = c.puts(c.WMGetPropListDescription(icons, c.True));
    return 0;
}
