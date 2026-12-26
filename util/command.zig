//! The command line of the small tools. All of them know --help and --version.

const common = @import("common.zig");
const c = common.c;

pub const Command = struct {
    /// Follows the name of the program
    usage: [*:0]const u8,
    help: [*:0]const u8,
    /// Those with one letter, as getopt() wants them
    letters: [*:0]const u8 = "hv",
    /// Ends with the ones that are in standard_options
    options: [*]const c.option = &standard_options,

    pub const standard_options = [_]c.option{
        option("version", 'v'),
        option("help", 'h'),
        @import("std").mem.zeroes(c.option),
    };

    pub fn option(name: [*:0]const u8, value: u8) c.option {
        return .{ .name = name, .has_arg = c.no_argument, .flag = null, .val = value };
    }

    pub const Arguments = [][*:0]u8;

    /// The value of the next option that only this tool has. After the last one it returns
    /// nothing, and then rest() is what remains.
    pub fn next(command: Command, arguments: Arguments) ?u8 {
        const found = c.getopt_long(@intCast(arguments.len), @ptrCast(arguments.ptr), command.letters, command.options, null);
        switch (found) {
            -1 => return null,
            'v' => {
                _ = c.printf("%s (Window Maker %s)\n", arguments[0], c.VERSION);
                c.exit(0);
            },
            'h' => {
                command.printUsage(arguments);
                _ = c.puts(command.help);
                c.exit(0);
            },
            '?' => command.refuse(arguments),
            else => return @intCast(found),
        }
    }

    pub fn rest(arguments: Arguments) Arguments {
        return arguments[@intCast(c.optind)..];
    }

    /// For tools without options of their own, and with so many arguments.
    pub fn only(command: Command, arguments: Arguments, comptime count: usize) *[count][*:0]u8 {
        while (command.next(arguments)) |_| {}
        const left = rest(arguments);
        if (left.len != count) command.refuse(arguments);
        return left[0..count];
    }

    /// Ends the program.
    pub fn refuse(command: Command, arguments: Arguments) noreturn {
        command.printUsage(arguments);
        c.exit(1);
    }

    fn printUsage(command: Command, arguments: Arguments) void {
        _ = c.printf("Usage: %s %s\n", arguments[0], command.usage);
    }
};
