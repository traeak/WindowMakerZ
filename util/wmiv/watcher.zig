//! Another process that removes our temporary folders when we have ended, no matter how: nobody
//! can do that after a crash or after SIGKILL.

const std = @import("std");
const c = std.c;
const gpa = @import("../common.zig").gpa;
const Dir = std.Io.Dir;

const io = std.Io.Threaded.global_single_threaded.io();

pub const Watcher = struct {
    /// Closed by the system when we end, which is what the other process waits for.
    socket: c.fd_t,
    process: c.pid_t,

    /// Null if there cannot be one.
    pub fn start() ?Watcher {
        var sockets: [2]c.fd_t = undefined;
        if (c.socketpair(c.AF.UNIX, c.SOCK.STREAM, 0, &sockets) != 0) return null;
        // They are often sent to both processes. The other one never gets them, not even right
        // after its start
        const held: HeldSignals = .start();
        defer held.release();
        const process = c.fork();
        if (process == 0) watch(sockets[1]);
        _ = c.close(sockets[1]);
        if (process < 0) {
            _ = c.close(sockets[0]);
            return null;
        }
        return .{ .socket = sockets[0], .process = process };
    }

    /// The folder will be removed. The path has to be absolute.
    pub fn add(watcher: Watcher, folder: [:0]const u8) void {
        // Without a signal if the other process is gone
        _ = c.send(watcher.socket, folder.ptr, folder.len + 1, c.MSG.NOSIGNAL);
    }
};

/// Those that ask us to end wait until they are released.
pub const HeldSignals = struct {
    before: c.sigset_t,

    pub fn start() HeldSignals {
        var signals = std.posix.sigemptyset();
        for ([_]c.SIG{ .HUP, .INT, .QUIT, .TERM }) |signal| std.posix.sigaddset(&signals, signal);
        var held: HeldSignals = undefined;
        _ = c.sigprocmask(c.SIG.BLOCK, &signals, &held.before);
        return held;
    }

    pub fn release(held: HeldSignals) void {
        _ = c.sigprocmask(c.SIG.SETMASK, &held.before, null);
    }
};

fn watch(socket: c.fd_t) noreturn {
    // The window would stay as long as the connection to the X server is open here
    _ = c.dup2(socket, 0);
    _ = close_range(1, std.math.maxInt(c_uint), 0);

    var names: std.ArrayList(u8) = .empty;
    var buffer: [256]u8 = undefined;
    while (true) {
        const count = c.read(0, &buffer, buffer.len);
        if (count <= 0) break;
        names.appendSlice(gpa, buffer[0..@intCast(count)]) catch break;
    }
    var folders = std.mem.tokenizeScalar(u8, names.items, 0);
    while (folders.next()) |folder| Dir.cwd().deleteTree(io, folder) catch {};
    c._exit(0);
}

extern "c" fn close_range(first: c_uint, last: c_uint, flags: c_int) c_int;

test Watcher {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const watcher = Watcher.start().?;
    for ([_][]const u8{ "one", "two" }) |name| {
        try tmp.dir.createDirPath(io, name);
        const path = try tmp.dir.realPathFileAlloc(io, name, std.testing.allocator);
        defer std.testing.allocator.free(path);
        watcher.add(path);
    }
    try tmp.dir.createDirPath(io, "one/inside");
    try tmp.dir.createDirPath(io, "three");
    _ = c.kill(watcher.process, .TERM);
    try tmp.dir.access(io, "one/inside", .{});

    _ = c.close(watcher.socket);
    var status: c_int = undefined;
    try std.testing.expectEqual(watcher.process, c.waitpid(watcher.process, &status, 0));
    try std.testing.expectEqual(0, status);
    for ([_][]const u8{ "one", "two" }) |name| try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, name, .{}));
    try tmp.dir.access(io, "three", .{});
}
