//! Closing windows. A program that hangs would never do it, so we also ask whether it is
//! still there. If it does not answer, the user can kill it.

const std = @import("std");
const common = @import("common.zig");
const appicons = @import("appicon.zig");
const dialogs = @import("dialogs.zig");
const events = @import("x11/events.zig");
const ewmh = @import("ewmh.zig");
const global = @import("global.zig");
const timers = @import("timers.zig");
const windows = @import("window.zig");
const x11_client = @import("x11/client.zig");
const c = common.c;
const tr = common.tr;

/// For an answer, in milliseconds.
const patience = 5000;

/// The program has to know WM_DELETE_WINDOW.
pub fn ask(window: *windows.Window, time: c.Time) void {
    x11_client.wClientSendProtocol(window, global.atom.wm.delete_window, time);
    if (!window.protocols.PING or window.answer_timer != 0) return;
    const ping = ewmh.atom(.wm_ping);
    events.sendMessage(window.client_win, global.atom.wm.protocols, .{ @bitCast(ping), @bitCast(time), @bitCast(window.client_win), 0, 0 });
    events.wSendRequests();
    window.answer_timer = timers.start(patience, window, noAnswer);
}

/// Whether the message was the answer of a program.
pub fn isAnswer(event: *const events.Event) bool {
    if (event.message_type != global.atom.wm.protocols or event.data.l[0] != @as(c_long, @bitCast(ewmh.atom(.wm_ping)))) return false;
    const window: *windows.Window = windows.wWindowFor(@bitCast(event.data.l[2])) orelse return true;
    timers.stop(&window.answer_timer);
    window.flags.is_silent = false;
    return true;
}

/// The user may be moving a window right now. So this sends a message to ourselves, which
/// waits until that is over.
fn noAnswer(window: *windows.Window) void {
    window.answer_timer = 0;
    window.flags.is_silent = true;
    events.sendMessage(window.frame.?.core.window, ewmh.atom(.wm_ping), @splat(0));
}

/// That message has come.
pub fn offerToKill(window: *windows.Window) void {
    if (!window.flags.is_silent) return;
    window.flags.is_silent = false;
    const state = &global.program.state;
    if (state.* != .normal) return;
    state.* = .modal;
    defer state.* = .normal;

    const question = std.fmt.allocPrintSentinel(common.gpa, "{s}{s}", .{
        appicons.shortName(window.wm_instance),
        tr(" does not respond.\nIf you kill it, any unsaved changes will be lost."),
    }, 0) catch common.oom();
    defer common.gpa.free(question);

    // It may close while we ask
    common.retain(window);
    defer common.release(window);
    const answer = dialogs.wWarningDialog(window.screen_ptr, tr("Kill Application"), question, tr("Cancel"), tr("Kill"));
    if (answer == dialogs.Answer.alternate and !window.flags.destroyed) x11_client.wClientKill(window);
}
