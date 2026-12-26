//! Options that are whole words with only one dash. getopt() does not know those.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;

pub const Arguments = struct {
    program: [*:0]const u8,
    left: []const [*:0]const u8,
    current: [:0]const u8 = "",

    pub fn of(count: c_int, arguments: [*]const [*:0]const u8) Arguments {
        return .{ .program = arguments[0], .left = arguments[1..@intCast(count)] };
    }

    pub fn next(arguments: *Arguments) ?[:0]const u8 {
        if (arguments.left.len == 0) return null;
        arguments.current = std.mem.span(arguments.left[0]);
        arguments.left = arguments.left[1..];
        return arguments.current;
    }

    /// What follows the option.
    pub fn value(arguments: *Arguments) [:0]const u8 {
        const option = arguments.current;
        return arguments.next() orelse arguments.explain("missing argument for '{s}'", .{option});
    }

    /// From 0 to 7.
    pub fn cutBuffer(arguments: *Arguments) u3 {
        const text = arguments.value();
        var number: c_int = undefined;
        if (c.sscanf(text, "%i", &number) != 1) arguments.fail("could not convert '{s}' to int", .{text});
        return std.math.cast(u3, number) orelse arguments.fail("invalid buffer number {d}", .{number});
    }

    /// The current one is wrong.
    pub fn refuse(arguments: Arguments) noreturn {
        arguments.explain("invalid argument '{s}'", .{arguments.current});
    }

    fn explain(arguments: Arguments, comptime format: []const u8, values: anytype) noreturn {
        arguments.fail(format ++ "\nTry '{s} --help' for more information", values ++ .{arguments.program});
    }

    /// Ends the program.
    pub fn fail(arguments: Arguments, comptime format: []const u8, values: anytype) noreturn {
        const text = std.fmt.allocPrintSentinel(common.gpa, format, values, 0) catch common.oom();
        _ = c.fprintf(c.stderr, "%s: %s\n", arguments.program, text.ptr);
        c.exit(1);
    }

    /// With the reason that a function of C left behind.
    pub fn failWithReason(arguments: Arguments, comptime format: []const u8, values: anytype) noreturn {
        arguments.fail(format ++ ", {s}", values ++ .{std.mem.span(c.strerror(std.c._errno().*))});
    }

    pub fn printVersion(arguments: Arguments) noreturn {
        _ = c.printf("%s (Window Maker %s)\n", arguments.program, c.VERSION);
        c.exit(0);
    }

    pub fn printHelp(arguments: Arguments, usage: [*:0]const u8, help: [*:0]const u8) noreturn {
        _ = c.printf("Usage: %s %s\n%s\n", arguments.program, usage, help);
        c.exit(0);
    }

    pub fn openDisplay(arguments: Arguments, name: [*:0]const u8) *c.Display {
        return c.XOpenDisplay(name) orelse
            arguments.fail("could not open display \"{s}\"", .{std.mem.span(c.XDisplayName(name))});
    }
};

/// Otherwise the connection to the X server can get the number, and what the program reads or
/// writes there.
pub fn isOpen(descriptor: c_int) bool {
    return c.fcntl(descriptor, c.F_GETFD) != -1;
}
