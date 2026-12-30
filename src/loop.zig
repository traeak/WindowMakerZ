//! The main loop: X events, timers, signals, dead children and changes of the
//! configuration.
//!
//! Dragging a window, a menu or a dialog has a loop of its own, which waits in
//! events.waitForInput() too. Only a request to leave is served there, because that
//! never returns. Everything else waits until the main loop has control again,
//! so that nothing changes behind the back of such a loop.

const std = @import("std");
const common = @import("common.zig");
const defaults = @import("defaults.zig");
const files = @import("base").files;
const shortcuts = @import("settingshortcuts.zig");
const events = @import("x11/events.zig");
const global = @import("global.zig");
const main = @import("main.zig");
const preferences = @import("preferences.zig");
const handlers = @import("base").handlers;
const paths = @import("base").paths;
const savedstates = @import("savedstates.zig");
const shutdown = @import("shutdown.zig");
const c = common.c;
const tr = common.tr;
const linux = std.os.linux;
const SIG = std.posix.SIG;

// Signals
//
// A handler may interrupt anything, also Xlib, and it may run in any thread:
// some libraries start their own. So it only takes a note and wakes up the loop.

/// The greatest one wins.
const Leave = enum(u8) { no, restart, exit, abort };

var leave: std.atomic.Value(u8) = .init(@backingInt(Leave.no));
var leave_signal: std.atomic.Value(c_int) = .init(0);
var reread: std.atomic.Value(bool) = .init(false);
/// Some may have died before we could notice, when wmaker restarts itself.
var child_died: std.atomic.Value(bool) = .init(true);
var wake_fd: c_int = -1;

fn handleSignal(sig: SIG) callconv(.c) void {
    const saved = std.c._errno().*;
    defer std.c._errno().* = saved;
    switch (sig) {
        .CHLD => child_died.store(true, .release),
        .USR2 => reread.store(true, .release),
        .USR1 => ask(sig, .restart),
        .QUIT => ask(sig, .abort),
        else => ask(sig, .exit),
    }
    const one: u64 = 1;
    _ = std.c.write(wake_fd, std.mem.asBytes(&one), @sizeOf(u64));
}

fn ask(sig: SIG, what: Leave) void {
    leave_signal.store(@intCast(@backingInt(sig)), .release);
    const before = leave.fetchMax(@backingInt(what), .acq_rel);
    if (what == .abort and before == @backingInt(Leave.abort)) {
        // The loop does not react any more
        std.posix.sigaction(sig, &.{ .handler = .{ .handler = SIG.DFL }, .mask = std.posix.sigemptyset(), .flags = 0 }, null);
        _ = std.c.raise(sig);
    }
}

fn ignoreSignal(_: SIG) callconv(.c) void {}

/// From here on signals are noted, and served as soon as something waits.
pub fn wLoopHandleSignals() void {
    wake_fd = std.c.eventfd(0, linux.EFD.CLOEXEC | linux.EFD.NONBLOCK);
    if (wake_fd < 0) {
        common.fatal(@src(), "could not create an eventfd", .{});
        std.process.exit(1);
    }
    handlers.addInput(wake_fd, wokenUp);

    const restart = std.posix.SA.RESTART;
    for ([_]SIG{ .TERM, .INT, .HUP, .QUIT, .USR1, .USR2 }) |sig| install(sig, handleSignal, restart);
    install(.CHLD, handleSignal, restart | std.posix.SA.NOCLDSTOP);
    // Children would inherit it if the signal was ignored; handlers are reset
    install(.PIPE, ignoreSignal, restart);

    // Whoever started us may have blocked some
    const all = std.posix.sigfillset();
    std.posix.sigprocmask(SIG.UNBLOCK, &all, null);
}

fn install(sig: SIG, handler: *const fn (SIG) callconv(.c) void, flags: @FieldType(std.posix.Sigaction, "flags")) void {
    std.posix.sigaction(sig, &.{ .handler = .{ .handler = handler }, .mask = std.posix.sigemptyset(), .flags = flags }, null);
}

fn wokenUp(fd: c_int) callconv(.c) void {
    var count: u64 = undefined;
    _ = std.c.read(fd, std.mem.asBytes(&count), @sizeOf(u64));
    // The exit script is running: wRunScript() stops to wait for it
    if (!leaving) leaveIfAsked();
}

/// Set when there is no way back.
var leaving = false;

fn leaveIfAsked() void {
    const what: Leave = @fromBackingInt(leave.swap(@backingInt(Leave.no), .acq_rel));
    const sig = leave_signal.load(.acquire);
    switch (what) {
        .no => return,
        .restart => {
            common.warning(@src(), "got signal %i - restarting", .{sig});
            leaving = true;
            global.program.state = .restarting;
            shutdown.Shutdown(.restart);
            main.Restart(null, c.True);
        },
        .exit => {
            common.warning(@src(), "got signal %i - exiting...", .{sig});
            leaving = true;
            global.program.state = .exiting;
            shutdown.Shutdown(.exit);
        },
        .abort => {
            common.fatal(@src(), "got signal %i", .{sig});
            leaving = true;
            main.wAbort(c.False);
        },
    }
}

// Children

pub const DeathCallback = fn (pid: c.pid_t, status: c_uint, data: ?*anyopaque) callconv(.c) void;

const DeathHandler = struct {
    pid: c.pid_t,
    callback: *const DeathCallback,
    data: ?*anyopaque,
};
var death_handlers: std.ArrayList(DeathHandler) = .empty;

/// Calls the function once, from the main loop, after this child has ended.
pub fn wAddDeathHandler(pid: c.pid_t, callback: *const DeathCallback, data: ?*anyopaque) void {
    death_handlers.append(common.gpa, .{ .pid = pid, .callback = callback, .data = data }) catch common.oom();
}

fn exitCode(status: c_int) c_uint {
    return @intCast((status >> 8) & 0xff);
}

fn buryChildren() void {
    // One signal may stand for many of them
    if (!child_died.swap(false, .acq_rel)) return;
    while (true) {
        var status: c_int = 0;
        const pid = std.c.waitpid(-1, &status, std.c.W.NOHANG);
        if (pid <= 0) return;
        savedstates.forgetProcess(pid);
        // A callback may start another child, or open a dialog
        while (takeHandler(pid)) |handler| handler.callback(pid, exitCode(status), handler.data);
    }
}

fn takeHandler(pid: c.pid_t) ?DeathHandler {
    for (death_handlers.items, 0..) |handler, i| {
        if (handler.pid == pid) return death_handlers.orderedRemove(i);
    }
    return null;
}

/// Runs a script of the user and waits until it ends. A signal to leave is
/// served in the meantime. Returns the exit code, or -1.
fn run(path: [*:0]const u8) c_int {
    // The shell also runs scripts that do not start with #!
    const argv = [_:null]?[*:0]const u8{ "/bin/sh", "-c", "\"$0\"", path };
    var pid: c.pid_t = 0;
    if (posix_spawn(&pid, argv[0].?, null, null, &argv, std.c.environ) != 0) return -1;
    while (true) {
        var status: c_int = 0;
        const got = std.c.waitpid(pid, &status, std.c.W.NOHANG);
        if (got < 0 and std.c._errno().* != @backingInt(std.c.E.INTR)) return -1;
        // Like the shell does it, for one that was killed
        if (got == pid) return if (status & 0x7f != 0) 128 + (status & 0x7f) else @intCast(exitCode(status));
        if (leaving and leave.load(.acquire) != @backingInt(Leave.no)) return 0;
        // Not events.waitForInput(): nothing here runs the timers, and their screens
        // may be gone already
        var fds = [_]std.c.pollfd{.{ .fd = wake_fd, .events = std.c.POLL.IN, .revents = 0 }};
        if (std.c.poll(&fds, fds.len, -1) > 0) wokenUp(wake_fd);
    }
}

extern "c" fn posix_spawn(
    pid: *c.pid_t,
    path: [*:0]const u8,
    actions: ?*const anyopaque,
    attributes: ?*const anyopaque,
    argv: [*:null]const ?[*:0]const u8,
    envp: [*:null]const ?[*:0]const u8,
) c_int;

fn runScript(name: [:0]const u8, failed: [*:0]const u8) void {
    const path = files.find(c.DEF_CONFIG_PATHS, name) orelse return;
    defer common.gpa.free(path);
    switch (run(path)) {
        0 => {},
        // What the shell says if it could not start it
        -1, 126, 127 => common.err(@src(), failed, .{path.ptr}),
        else => |code| common.warning(@src(), tr("%s: ended with exit code %i"), .{ path.ptr, code }),
    }
}

pub fn wRunInitScript() void {
    runScript(c.DEF_INIT_SCRIPT, tr("%s:could not execute initialization script"));
}

pub fn wRunExitScript() void {
    leaving = true;
    runScript(c.DEF_EXIT_SCRIPT, tr("%s:could not execute exit script"));
}

// Changes of the configuration

const watched_files = [_][]const u8{ "WMRootMenu.json", "WMWindowAttributes.json", "WindowMaker.json", "WMGLOBAL.json" };
var config_changed = false;

fn watchConfiguration() void {
    const fd = std.c.inotify_init1(linux.IN.CLOEXEC | linux.IN.NONBLOCK);
    if (fd < 0) {
        common.warning(@src(), tr("could not initialise an inotify instance." ++
            " Changes to the defaults database will require" ++
            " a restart to take effect. Check your kernel!"), .{});
        return;
    }
    const path = paths.userConfig();
    // Only when a file is complete, or somebody has moved it there
    if (std.c.inotify_add_watch(fd, path, linux.IN.CLOSE_WRITE | linux.IN.MOVED_TO | linux.IN.DELETE_SELF) < 0) {
        common.warning(@src(), tr("could not add an inotify watch on path %s." ++
            " Changes to the defaults database will require" ++
            " a restart to take effect."), .{path.ptr});
        _ = std.c.close(fd);
        return;
    }
    handlers.addInput(fd, readChanges);
}

fn readChanges(fd: c_int) callconv(.c) void {
    const Event = linux.inotify_event;
    var buffer: [4096]u8 align(@alignOf(Event)) = undefined;
    while (true) {
        const n = std.c.read(fd, &buffer, buffer.len);
        if (n <= 0) return;
        var i: usize = 0;
        while (i < n) {
            const event: *const Event = @ptrCast(@alignCast(&buffer[i]));
            i += @sizeOf(Event) + event.len;
            if (event.mask & linux.IN.Q_OVERFLOW != 0) config_changed = true;
            if (event.getName()) |name| {
                for (watched_files) |file| if (std.mem.eql(u8, name, file)) {
                    config_changed = true;
                };
            }
            if (event.mask & linux.IN.DELETE_SELF != 0) {
                common.warning(@src(), tr("the defaults database has been deleted!" ++
                    " Restart Window Maker to create the database" ++ " with the default settings"), .{});
            }
            if (event.mask & linux.IN.UNMOUNT != 0) {
                common.warning(@src(), tr("the unit containing the defaults database has" ++
                    " been unmounted. Setting --static mode." ++ " Any changes will not be saved."), .{});
                preferences.flags.noupdates = true;
            }
            // Comes after each of the two
            if (event.mask & linux.IN.IGNORED != 0) {
                handlers.deleteInput(fd);
                _ = std.c.close(fd);
                return;
            }
        }
    }
}

fn rereadConfiguration() void {
    const asked = reread.swap(false, .acq_rel);
    if (asked) common.warning(@src(), "got signal %i - rereading defaults", .{@as(c_int, @backingInt(SIG.USR2))});
    if (!asked and !config_changed) return;
    if (config_changed) common.message(@src(), tr("Inotify: Reading config files in defaults database."), .{});
    config_changed = false;

    defaults.checkFiles();
    shortcuts.rebuildTree();
}

// The loop

/// For what waits while the window manager keeps working. The configuration is
/// not read again there: menus that are still in use could disappear.
pub fn nextEvent() events.Event {
    leaveIfAsked();
    var event: events.Event = undefined;
    events.wNextEvent(&event);
    leaveIfAsked();
    return event;
}

pub fn EventLoop() noreturn {
    watchConfiguration();
    while (true) {
        leaveIfAsked();
        buryChildren();
        rereadConfiguration();
        handlers.checkTimers();

        // Idle handlers and timers may have caused events that Xlib has read
        // already: look again before waiting
        if (events.wPendingEvents() == 0 and handlers.checkIdle()) continue;
        if (events.wPendingEvents() == 0) {
            _ = events.waitForInput(true);
            continue;
        }
        var event: events.Event = undefined;
        events.next(&event);
        events.wHandleEvent(&event);
    }
}
