//! Takes over the icons of a set of icons.

const plist = @import("plist.zig");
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
    const path = c.wdefaultspathfordomain("WMWindowAttributes");
    const windows = c.WMReadPropListFromFile(path) orelse {
        _ = c.printf("%s: could not load WindowMaker configuration file \"%s\".\n", program, path);
        return 1;
    };
    const icons = c.WMReadPropListFromFile(file) orelse {
        _ = c.printf("%s: could not load icon set file \"%s\".\n", program, file);
        return 1;
    };
    if (!plist.isDictionary(windows)) return refuse(program, path);
    if (!plist.isDictionary(icons)) return refuse(program, file);

    var names: plist.Keys = .of(icons);
    defer names.deinit();
    while (names.next()) |name| {
        const icon = c.WMGetFromPLDictionary(icons, name);
        if (!plist.isDictionary(icon)) continue;
        if (c.WMGetFromPLDictionary(windows, name)) |attributes| {
            // Does nothing if that is no dictionary
            _ = c.WMMergePLDictionaries(attributes, icon, c.True);
        } else c.WMPutInPLDictionary(windows, name, icon);
    }
    return plist.write(windows, path, program);
}

fn refuse(program: [*:0]const u8, path: [*:0]const u8) c_int {
    _ = c.printf("%s: \"%s\" is not a dictionary\n", program, path);
    return 1;
}
