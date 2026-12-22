//! Where the files of the user are.
//!
//! Configuration: $XDG_CONFIG_HOME/windowmaker, or ~/.config/windowmaker
//! Things that wmaker remembers: $XDG_STATE_HOME/windowmaker, or
//! ~/.local/state/windowmaker

const std = @import("std");
const common = @import("common.zig");
const migrate = @import("migrate.zig");
const gpa = common.gpa;
const io = common.io;
const oom = common.oom;
const tr = common.tr;
const Dir = std.Io.Dir;

/// In findfile.c, which knows where things are installed.
extern const W_GlobalDefaultsDirectory: [*:0]const u8;
extern fn wgethomedir() [*:0]const u8;
extern fn wexpandpath(path: [*:0]const u8) ?[*:0]u8;

const Base = enum {
    config,
    state,

    var found: std.EnumArray(Base, ?[:0]const u8) = .initFill(null);

    fn get(base: Base) [:0]const u8 {
        if (found.get(base)) |path| return path;
        const variable, const default = switch (base) {
            .config => .{ "XDG_CONFIG_HOME", ".config" },
            .state => .{ "XDG_STATE_HOME", ".local/state" },
        };
        const path = join(&.{ std.mem.span(wgethomedir()), default });
        if (std.c.getenv(variable)) |value| {
            // The specification says to ignore other paths
            if (std.fs.path.isAbsolute(std.mem.span(value))) {
                gpa.free(path);
                found.set(base, join(&.{std.mem.span(value)}));
                return found.get(base).?;
            }
        }
        found.set(base, path);
        return path;
    }
};

fn join(parts: []const []const u8) [:0]u8 {
    return std.fs.path.joinZ(gpa, parts) catch oom();
}

/// The directories, also if the variables are not set. Null for others.
export fn W_XdgDirectory(variable: [*:0]const u8) ?[*:0]const u8 {
    const name = std.mem.span(variable);
    if (std.mem.eql(u8, name, "XDG_CONFIG_HOME")) return Base.config.get().ptr;
    if (std.mem.eql(u8, name, "XDG_STATE_HOME")) return Base.state.get().ptr;
    return null;
}

const Paths = struct {
    config: [:0]const u8,
    state: [:0]const u8,

    var found: ?Paths = null;

    /// The first time, it copies the files from where they used to be.
    fn get() Paths {
        if (found) |paths| return paths;
        const paths: Paths = .{
            .config = join(&.{ Base.config.get(), "windowmaker" }),
            .state = join(&.{ Base.state.get(), "windowmaker" }),
        };
        found = paths;

        const home = std.mem.span(wgethomedir());
        const root = std.c.getenv("WMAKER_USER_ROOT");
        const expanded = if (root) |path| wexpandpath(path) else null;
        const old: [:0]const u8 = if (expanded) |path| std.mem.span(path) else join(&.{ home, "GNUstep" });
        defer gpa.free(old);
        const history = join(&.{ Base.state.get(), "WindowMaker" });
        defer gpa.free(history);
        migrate.run(.{
            .home = home,
            .old = old,
            .old_history = history,
            .config = paths.config,
            .state = paths.state,
        });
        return paths;
    }
};

/// Do not free it.
export fn wuserconfigpath() [*:0]const u8 {
    return Paths.get().config.ptr;
}

/// Do not free it.
export fn wuserstatepath() [*:0]const u8 {
    return Paths.get().state.ptr;
}

/// Free it.
pub export fn wdefaultspathfordomain(c_domain: [*:0]const u8) [*:0]u8 {
    const domain = std.mem.span(c_domain);
    const paths = Paths.get();
    const dir = if (isState(domain)) paths.state else paths.config;
    return std.fmt.allocPrintSentinel(gpa, "{s}/{s}.json", .{ dir, domain }, 0) catch oom();
}

/// The session, and that of each screen if there are several.
pub fn isState(domain: []const u8) bool {
    const screen = std.mem.cutPrefix(u8, domain, "WMState") orelse return false;
    if (screen.len == 0) return true;
    if (screen[0] != '.' or screen.len == 1) return false;
    for (screen[1..]) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

/// The settings of the system. The administrator may still have a file from
/// before they were JSON. Free it.
export fn wglobaldefaultspathfordomain(domain: [*:0]const u8) [*:0]u8 {
    const dir = W_GlobalDefaultsDirectory;
    const path = std.fmt.allocPrintSentinel(gpa, "{s}/{s}.json", .{ dir, domain }, 0) catch oom();
    if (!exists(path)) {
        const old = std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ dir, domain }, 0) catch oom();
        if (exists(old)) {
            gpa.free(path);
            return old;
        }
        gpa.free(old);
    }
    return path;
}

fn exists(path: []const u8) bool {
    Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

fn isBelow(path: []const u8, dir: []const u8) bool {
    const rest = std.mem.cutPrefix(u8, path, dir) orelse return false;
    return std.mem.endsWith(u8, dir, "/") or std.mem.startsWith(u8, rest, "/");
}

fn isOurs(path: []const u8) bool {
    const paths = Paths.get();
    return isBelow(path, paths.config) or isBelow(path, paths.state);
}

/// Creates the directory of a file. A path that ends in a slash is a directory
/// itself. Refuses to create anything outside of our directories.
///
/// Returns 1 on success, 0 on failure
pub export fn wmkdirhier(c_path: [*:0]const u8) c_int {
    const path = std.mem.span(c_path);
    if (!isOurs(path)) return 0;

    const dir = path[0..std.mem.findScalarLast(u8, path, '/').?];
    Dir.cwd().createDirPath(io, dir) catch {
        common.err(@src(), tr("Could not create component %s"), .{c_path});
        return 0;
    };
    return 1;
}

/// Removes a directory with everything in it. Refuses to remove anything
/// outside of our directories.
///
/// Returns 1 on success, 0 on failure
export fn wrmdirhier(c_path: [*:0]const u8) c_int {
    const path = std.mem.span(c_path);
    if (!isOurs(path)) return 0;

    Dir.cwd().deleteTree(io, path) catch return 0;
    return 1;
}

test isBelow {
    try std.testing.expect(isBelow("/home/me/.config/windowmaker/x", "/home/me/.config/windowmaker"));
    try std.testing.expect(isBelow("/x/y", "/x/"));
    try std.testing.expect(!isBelow("/home/me/.config/windowmaker2/x", "/home/me/.config/windowmaker"));
    try std.testing.expect(!isBelow("/home/me", "/home/me"));
}

test isState {
    for ([_][]const u8{ "WMState", "WMState.0", "WMState.12" }) |name| try std.testing.expect(isState(name));
    for ([_][]const u8{ "WMStat", "WMState.", "WMStates", "WMState.AcKQtW", "WindowMaker" }) |name| {
        try std.testing.expect(!isState(name));
    }
}
