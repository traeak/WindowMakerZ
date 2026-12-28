//! What the program is called and where its files are.

const std = @import("std");
const cast = @import("cast").cast;
const base = @import("base");
const common = @import("common.zig");
const notification = @import("notification.zig");
const dupe = common.dupe;
const w_save_defaults_changes = @import("userdefaults.zig").w_save_defaults_changes;
const gpa = common.gpa;
const oom = common.oom;
const span = std.mem.span;

/// struct W_Application in WINGsP.h
const Application = extern struct {
    name: ?[*:0]u8 = null,
    argc: c_int = 0,
    argv: ?[*:null]?[*:0]u8 = null,
    resource_path: ?[*:0]u8 = null,
};

export var WMApplication: Application = .{};

export fn W_ApplicationInitialized() c_int {
    return @intFromBool(base.message.program != null);
}

export fn WMInitializeApplication(name: [*:0]const u8, argc: *const c_int, argv: [*]const [*:0]const u8) void {
    base.start(argv[0]);

    const args = argv[0..cast(usize, argc.*)];
    const copy = gpa.allocSentinel(?[*:0]u8, args.len, null) catch oom();
    for (copy, args) |*to, from| to.* = dupe(span(from));
    WMApplication.name = dupe(span(name));
    WMApplication.argc = argc.*;
    WMApplication.argv = copy.ptr;
}

/// Also saves the settings.
export fn WMReleaseApplication() void {
    w_save_defaults_changes();
    notification.removeAll();
    if (WMApplication.name) |name| gpa.free(span(name));
    WMApplication.name = null;
    if (WMApplication.argv) |argv| {
        for (span(argv)) |arg| gpa.free(span(arg.?));
        gpa.free(span(argv));
    }
    WMApplication.argv = null;
}

export fn WMSetResourcePath(path: [*:0]const u8) void {
    if (WMApplication.resource_path) |old| gpa.free(span(old));
    WMApplication.resource_path = dupe(span(path));
}

pub export fn WMGetApplicationName() ?[*:0]const u8 {
    return WMApplication.name;
}

/// Looks in the resource path, and then in the directory of the program. The
/// type is the name of a directory in there, or null.
export fn WMPathForResourceOfType(resource: ?[*:0]const u8, kind: ?[*:0]const u8) ?[*:0]u8 {
    const name = span(resource orelse return null);
    if (WMApplication.resource_path) |dir| {
        if (find(span(dir), kind, name)) |path| return path;
    }
    const argv = WMApplication.argv orelse return null;
    const program = span(argv[0] orelse return null);
    const slash = std.mem.findScalarLast(u8, program, '/') orelse return null;
    return find(program[0..slash], kind, name);
}

fn find(dir: []const u8, kind: ?[*:0]const u8, name: []const u8) ?[*:0]u8 {
    const path = if (kind) |k|
        std.fmt.allocPrintSentinel(gpa, "{s}/{s}/{s}", .{ dir, k, name }, 0) catch oom()
    else
        std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ dir, name }, 0) catch oom();
    if (std.c.access(path, std.c.F_OK) == 0) return path;
    gpa.free(path);
    return null;
}
