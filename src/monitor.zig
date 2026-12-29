//! The process that starts the window manager, and starts it again after a crash.

const std = @import("std");
const common = @import("common.zig");
const crashdialog = @import("crashdialog.zig");
const display = @import("x11/display.zig");
const input = @import("x11/input.zig");
const main = @import("main.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;

/// After a crash that comes sooner than that the user has to decide.
const soon = 3;

/// What can be started if we crash.
var other_managers: std.ArrayList([*:0]u8) = .empty;

pub fn listOtherManagers() void {
    if (std.c.getenv("WINDOWMAKER_ALT_WM")) |own| {
        if (std.mem.trim(u8, std.mem.span(own), " ").len > 0) addManager(own);
    }
    for ([_][*:0]const u8{ "blackbox", "metacity", "fvwm", "twm", "rxvt", "xterm" }) |name| addManager(name);
}

fn addManager(command: [*:0]const u8) void {
    other_managers.append(gpa, common.copyText(command)) catch common.oom();
}

/// Starts this program again with one more argument. Returns the exit status.
pub fn watch(own: []const [*:0]const u8) c_int {
    const arguments = gpa.allocSentinel(?[*:0]const u8, own.len + 1, null) catch common.oom();
    defer gpa.free(arguments);
    for (arguments[0..own.len], own) |*copy, argument| copy.* = argument;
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
    if (display.wOpenDisplay(null) == 0) {
        common.err(@src(), tr("cannot open connection for crashing dialog panel. Aborting."), .{});
        return false;
    }
    // TODO: make sure that window states are saved and restored
    input.wGrabServer();
    const action = crashdialog.wShowCrashingDialogPanel(signal);
    display.wCloseDisplay();
    if (action != crashdialog.Action.start_alternate) return action != crashdialog.Action.abort;

    common.message(@src(), tr("trying to start alternate window manager..."), .{});
    for (other_managers.items) |command| main.Restart(command, c.False);
    common.fatal(@src(), tr("failed to start alternate window manager. Aborting."), .{});
    return false;
}
