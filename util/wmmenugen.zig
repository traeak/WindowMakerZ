//! Makes a menu from the files that programs install for it.

const std = @import("std");
const common = @import("common.zig");
const desktop_entry = @import("wmmenugen/desktop_entry.zig");
const plist = @import("plist.zig");
const programs = @import("wmmenugen/programs.zig");
const wmconfig = @import("wmmenugen/wmconfig.zig");
const Menu = @import("wmmenugen/menu.zig").Menu;
const c = common.c;
const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;
const Error = Allocator.Error;

const io = std.Io.Threaded.global_single_threaded.io();

const Parser = enum { xdg, wmconfig };

const help =
    "Dynamically generate a menu in Property List format for Window Maker\n" ++
    "\n" ++
    "  -h, --help\t\tdisplay this help and exit\n" ++
    "  -parser=<name>\tspecify the format of the input, see below\n" ++
    "  --version\t\toutput version information and exit\n" ++
    "\n" ++
    "fspec: the file to be converted or the directory containing all the menu files\n" ++
    "\n" ++
    "Known parsers:\n" ++
    "  xdg\t\tDesktop Entry from FreeDesktop standard\n" ++
    "  wmconfig\tfrom the menu generation tool by the same name";

/// The exit status.
const Status = enum(c_int) { done = 0, failed = 1, wrong_arguments = 2 };

pub export fn main(count: c_int, arguments: [*]const [*:0]const u8) c_int {
    var arena: std.heap.ArenaAllocator = .init(common.gpa);
    defer arena.deinit();
    const status = run(arena.allocator(), arguments[0..@intCast(count)]) catch common.oom();
    return @backingInt(status);
}

fn run(arena: Allocator, arguments: []const [*:0]const u8) Error!Status {
    const program = arguments[0];
    var reader: Reader = .{ .arena = arena };
    var parser: ?Parser = null;
    var i: usize = 1;
    while (i < arguments.len) : (i += 1) {
        const argument = std.mem.span(arguments[i]);
        if (std.mem.eql(u8, argument, "--version")) {
            _ = c.printf("%s (Window Maker %s)\n", program, c.VERSION);
            return .done;
        }
        if (isOneOf(argument, &.{ "-h", "-help", "--help" })) {
            _ = c.printf("Usage: %s -parser:<parser> fspec [fspec...]\n", program);
            _ = c.puts(help);
            return .done;
        }
        if (parserIn(argument)) |after| {
            const name = after orelse next: {
                i += 1;
                if (i < arguments.len) break :next std.mem.span(arguments[i]);
                _ = c.fprintf(c.stderr, "%s: Missing parser name after \"-parser\"\n", program);
                return .wrong_arguments;
            };
            parser = std.meta.stringToEnum(Parser, name) orelse {
                _ = c.fprintf(c.stderr, "%s: Unknown parser \"%s\"\n", program, name.ptr);
                return .wrong_arguments;
            };
            continue;
        }
        const known = parser orelse {
            _ = c.fprintf(c.stderr, "%s: argument \"%s\" with no valid parser\n", program, argument.ptr);
            return .wrong_arguments;
        };

        var status: c.struct_stat = undefined;
        if (c.stat(argument, &status) == -1) {
            _ = c.fprintf(c.stderr, "%s: unable to stat \"%s\", %s\n", program, argument.ptr, c.strerror(std.c._errno().*));
            return .failed;
        }
        switch (status.st_mode & c.S_IFMT) {
            c.S_IFREG => try reader.readFile(known, argument),
            c.S_IFDIR => try reader.readDir(known, argument, true),
            else => {
                _ = c.fprintf(c.stderr, "%s: \"%s\" is not a file or directory\n", program, argument.ptr);
                return .failed;
            },
        }
    }

    if (reader.menu.isEmpty()) {
        _ = c.fprintf(c.stderr, "%s: parsers failed to create a valid menu\n", program);
        return .failed;
    }
    plist.print(try reader.menu.toList(arena, programs.findTerminal()));
    return .done;
}

fn isOneOf(argument: []const u8, names: []const []const u8) bool {
    for (names) |name| if (std.mem.eql(u8, argument, name)) return true;
    return false;
}

/// The name after "-parser=". It is null if that is the next argument.
fn parserIn(argument: [:0]const u8) ??[:0]const u8 {
    const option = "-parser";
    if (!std.mem.startsWith(u8, argument, option)) return null;
    if (argument.len == option.len) return @as(?[:0]const u8, null);
    return switch (argument[option.len]) {
        // The colon is older
        '=', ':' => argument[option.len + 1 ..],
        else => null,
    };
}

const Reader = struct {
    arena: Allocator,
    menu: Menu = .{ .name = "Applications" },

    /// Those that we may not read are left out.
    fn readFile(reader: *Reader, parser: Parser, path: []const u8) Error!void {
        const text = Dir.cwd().readFileAlloc(io, path, reader.arena, .unlimited) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return,
        };
        switch (parser) {
            .xdg => try desktop_entry.read(&reader.menu, reader.arena, text),
            .wmconfig => try wmconfig.read(&reader.menu, reader.arena, text),
        }
    }

    /// With all that is in it. Links to other directories are not followed there.
    fn readDir(reader: *Reader, parser: Parser, path: []const u8, may_be_link: bool) Error!void {
        var dir = Dir.cwd().openDir(io, path, .{ .iterate = true, .follow_symlinks = may_be_link }) catch return;
        defer dir.close(io);
        var entries = dir.iterate();
        while (entries.next(io) catch null) |entry| {
            const inner = try std.fs.path.join(reader.arena, &.{ path, entry.name });
            // Not every file system tells the kind
            if (entry.kind == .directory or entry.kind == .unknown) try reader.readDir(parser, inner, false);
            if (entry.kind != .directory) try reader.readFile(parser, inner);
        }
    }
};
