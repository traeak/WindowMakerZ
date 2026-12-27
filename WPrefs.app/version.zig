//! Whether the window manager that is installed understands the settings.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;

pub const Version = struct {
    numbers: [3]c_int,

    /// Asks the window manager.
    pub fn ofWindowManager() error{ OutOfMemory, NoAnswer, Unknown }!Version {
        const program: [*:0]const u8 = std.c.getenv("WMAKER_BIN_NAME") orelse "wmaker";
        const command = try std.mem.concatWithSentinel(common.gpa, u8, &.{ std.mem.span(program), " --version" }, 0);
        defer common.gpa.free(command);
        const answer = c.popen(command, "r") orelse return error.NoAnswer;
        defer _ = c.pclose(answer);
        var buffer: [1024]u8 = undefined;
        if (c.fgets(&buffer, buffer.len, answer) == null) return error.NoAnswer;
        return parse(@ptrCast(&buffer));
    }

    fn parse(text: [*:0]const u8) error{Unknown}!Version {
        var version: Version = undefined;
        const n = &version.numbers;
        for ([_][*:0]const u8{ "Window Maker %i.%i.%i", "WindowMaker %i.%i.%i" }) |format| {
            if (c.sscanf(text, format, &n[0], &n[1], &n[2]) == 3) return version;
        }
        return error.Unknown;
    }

    pub fn isTooOld(version: Version) bool {
        const n = version.numbers;
        return n[0] == 0 and (n[1] < 18 or n[2] < 0);
    }

    /// The settings may be others.
    pub fn isTooNew(version: Version) bool {
        const n = version.numbers;
        return n[0] > 1 or n[0] == 1 and n[1] > 0;
    }
};
