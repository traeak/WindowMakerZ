//! The process that starts the window manager, and starts it again after a crash.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const tr = common.tr;

/// After a crash that comes sooner than that the user has to decide.
const soon = 3;

/// Returns the exit status for the program.
export fn MonitorLoop(argc: c_int, argv: [*]const ?[*:0]const u8) c_int {
    const own = argv[0..cast(usize, argc)];
    const arguments = gpa.allocSentinel(?[*:0]const u8, own.len + 1, null) catch common.oom();
    defer gpa.free(arguments);
    @memcpy(arguments[0..own.len], own);
    // The window manager knows from the last one whether it is the first time
    const last = &arguments[own.len];
    last.* = "--for-real";

    while (true) : (last.* = "--for-real-") {
        const start = c.time(null);
        const pid = std.c.fork();
        if (pid == 0) _ = execvp(arguments[0].?, arguments);
        if (pid <= 0) {
            common.err(@src(), tr("Error respawning Window Maker"), .{});
            c.exit(1);
        }

        const status = waitFor(pid) orelse {
            common.err(@src(), tr("Error during monitoring of Window Maker process."), .{});
            return 1;
        };
        const signal = status & 0x7f;
        // As a shell does
        if (signal == 0) return status >> 8 & 0xff;
        if (!isCrash(signal)) return 128 + signal;

        if (c.time(null) - start < soon and !startAgain(signal)) return 1;
        common.warning(@src(), tr("Window Maker exited due to a crash (signal %i) and will be restarted."), .{signal});
    }
}

extern "c" fn execvp(file: [*:0]const u8, arguments: [*:null]const ?[*:0]const u8) c_int;

/// Returns null if that is not possible. There may be other children, from before
/// this program was started.
fn waitFor(pid: c.pid_t) ?c_int {
    while (true) {
        var status: c_int = 0;
        const exited = std.c.waitpid(-1, &status, 0);
        if (exited < 0) return null;
        if (exited == pid) return status;
    }
}

fn isCrash(signal: c_int) bool {
    for ([_]std.c.SIG{ .SEGV, .BUS, .ILL, .ABRT, .FPE }) |crash| if (signal == @backingInt(crash)) return true;
    return false;
}

/// Asks the user. Does not return if another window manager could be started.
fn startAgain(signal: c_int) bool {
    if (c.wOpenDisplay(null) == 0) {
        common.err(@src(), tr("cannot open connection for crashing dialog panel. Aborting."), .{});
        return false;
    }
    // TODO: make sure that window states are saved and restored
    c.wGrabServer();
    const action = c.wShowCrashingDialogPanel(signal);
    c.wCloseDisplay();
    if (action != c.WMStartAlternate) return action != c.WMAbort;

    common.message(@src(), tr("trying to start alternate window manager..."), .{});
    for (0..cast(usize, c.WMGetArrayItemCount(c.wPreferences.fallbackWMs))) |i|
        c.Restart(@ptrCast(c.WMGetFromArray(c.wPreferences.fallbackWMs, cast(c_int, i))), c.False);
    common.fatal(@src(), tr("failed to start alternate window manager. Aborting."), .{});
    return false;
}
