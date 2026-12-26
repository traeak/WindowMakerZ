//! Gives the fonts of a style the names that fontconfig knows.

const fonts = @import("fonts.zig");
const plist = @import("plist.zig");
const common = @import("common.zig");
const c = common.c;
const Command = @import("command.zig").Command;

const command: Command = .{
    .usage = "[-h] [-v] [--keep-xlfd] <style_file>",
    .help =
    \\Converts fonts in a style file into fontconfig format
    \\
    \\  -h, --help     display this help and exit
    \\  -v, --version  output version information and exit
    \\  --keep-xlfd    preserve the original xlfd by appending a ':xlfd=<xlfd>' hint
    \\                 to the font name. This property is not used by the fontconfig
    \\                 matching engine to find the font, but it is useful as a hint
    \\                 about what the original font was to allow hand tuning the
    \\                 result or restoring the xlfd. The default is to not add it
    \\                 as it results in long, unreadable and confusing names.
    ,
    .options = &([_]c.option{Command.option("keep-xlfd", 'k')} ++ Command.standard_options),
};

pub export fn main(count: c_int, all: [*][*:0]u8) c_int {
    const arguments = all[0..@intCast(count)];
    const program = arguments[0];
    var keep_old_names = false;
    while (command.next(arguments)) |_| keep_old_names = true;
    const rest = Command.rest(arguments);
    if (rest.len != 1) command.refuse(arguments);
    const file = rest[0];

    var status: c.struct_stat = undefined;
    if (c.stat(file, &status) != 0) {
        c.perror(file);
        return 1;
    }
    if (status.st_mode & c.S_IFMT != c.S_IFREG) {
        _ = c.fprintf(c.stderr, "%s: `%s' is not a regular file\n", program, file);
        return 1;
    }

    // The names of the fonts depend on it
    _ = c.setlocale(c.LC_ALL, "");
    c.WMPLSetCaseSensitive(c.False);

    const style = c.WMReadPropListFromFile(file) orelse {
        c.perror(file);
        _ = c.printf("%s: could not load style file\n", program);
        return 1;
    };
    if (!plist.isDictionary(style)) {
        _ = c.printf("%s: '%s' is not a well formatted style file\n", program, file);
        return 1;
    }
    for (fonts.names ++ [_][:0]const u8{ "SystemFont", "BoldSystemFont" }) |name| {
        const old = plist.textOf(plist.get(style, name)) orelse continue;
        const new = fonts.converted(old, keep_old_names) orelse continue;
        defer common.gpa.free(new);
        plist.putText(style, name, new);
    }
    return plist.writeNamed(style, file, program);
}
