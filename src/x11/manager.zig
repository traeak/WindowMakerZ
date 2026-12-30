//! Being the window manager of a screen. With ICCCM 2.0, whoever owns the selection
//! WM_S0 (for screen 0) is it. Another one takes over by taking the selection.

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const c = common.c;
const tr = common.tr;
const events = @import("events.zig");
const global = @import("../global.zig");
const preferences = @import("../preferences.zig");
const properties = @import("properties.zig");
const screens = @import("../screen.zig");
const shutdown = @import("../shutdown.zig");
const startup = @import("../startup.zig");

/// Optional, see BUILDING.md.
const can_replace = @hasDecl(c, "USE_ICCCM_WMREPLACE");
const patience = 15; // seconds

/// Returns false if there is another one, which does not go or should not go. The
/// info window has what we announce about ourselves, and owns the selection.
pub fn wBecomeManager(screen: *screens.Screen) c.Bool {
    if (!can_replace) {
        createInfoWindow(screen);
        return c.True;
    }
    var buffer: [16]u8 = undefined;
    const name = std.fmt.bufPrintSentinel(&buffer, "WM_S{d}", .{screen.screen}, 0) catch unreachable;
    const selection = c.XInternAtom(display.dpy, name, c.False);
    screen.sn_atom = selection;
    if (selection == c.None) return c.False;

    const other = c.XGetSelectionOwner(display.dpy, selection);
    if (other != c.None) {
        if (!preferences.flags.replace) {
            common.message(@src(), tr("another window manager is running"), .{});
            common.warning(@src(), tr("use the --replace flag to replace it"), .{});
            return c.False;
        }
        _ = c.XSelectInput(display.dpy, other, c.StructureNotifyMask);
    }
    createInfoWindow(screen);
    _ = c.XSetSelectionOwner(display.dpy, selection, screen.info_window, c.CurrentTime);
    if (other != c.None) {
        if (!waitUntilGone(other)) {
            common.warning(@src(), tr("other window manager hasn't exited!"), .{});
            return c.False;
        }
        common.message(@src(), tr("replacing the other window manager"), .{});
    }
    if (c.XGetSelectionOwner(display.dpy, selection) != screen.info_window) return c.False;

    events.announce(screen.root_win, selection, .{ c.CurrentTime, @bitCast(selection), @bitCast(screen.info_window), 0, 0 });
    return c.True;
}

/// Somebody else can manage the screen after this. Our window takes the selection with it.
pub fn wStopManaging(screen: *const screens.Screen) void {
    _ = c.XSelectInput(display.dpy, screen.root_win, c.NoEventMask);
    if (@hasDecl(c, "USE_RANDR")) {
        if (global.xext.randr.supported != 0) c.XRRSelectInput(display.dpy, screen.root_win, 0);
    }
    if (screen.info_window != c.None) _ = c.XDestroyWindow(display.dpy, screen.info_window);
}

fn createInfoWindow(screen: *screens.Screen) void {
    screen.info_window = c.XCreateSimpleWindow(display.dpy, screen.root_win, 0, 0, 10, 10, 0, 0, 0);
}

fn waitUntilGone(window: c.Window) bool {
    const pause = 100; // milliseconds
    for (0..patience * 1000 / pause) |i| {
        const passed = i * pause;
        if (passed % 1000 == 0)
            common.message(@src(), tr("waiting %lus for other window manager to exit"), .{@as(c_ulong, patience - passed / 1000)});
        var event: events.Event = undefined;
        if (events.wTakeEventOf(c.StructureNotifyMask, window, &event) != 0 and event.type == c.DestroyNotify) return true;
        common.sleep(pause * 1000);
    }
    return false;
}

/// Somebody asks for a selection. They have to get an answer in any case, or they
/// would wait.
pub fn answer(request: *const c.XSelectionRequestEvent) void {
    if (!can_replace) return;
    // Without a property, it is an old program
    const property = if (request.property != c.None) request.property else request.target;
    const known = isOurs(request) and request.target == c.XInternAtom(display.dpy, "VERSION", c.False);
    if (known) {
        // Of the ICCCM
        const icccm = [_]c_long{ 2, 0 };
        properties.wSetNumbers(request.requestor, property, c.XA_INTEGER, &icccm, icccm.len);
    } else {
        const selection: ?[*:0]u8 = c.XGetAtomName(display.dpy, request.selection);
        const target: ?[*:0]u8 = c.XGetAtomName(display.dpy, request.target);
        common.warning(@src(), "received SelectionRequest(%s) for target=\"%s\" from requestor 0x%lX but we have no answer", .{ selection, target, request.requestor });
        if (selection) |name| _ = c.XFree(name);
        if (target) |name| _ = c.XFree(name);
    }
    events.answerSelection(request, if (known) property else c.None);
}

fn isOurs(request: *const c.XSelectionRequestEvent) bool {
    const screen: *const screens.Screen = startup.wScreenForWindow(request.owner) orelse return false;
    return request.owner == screen.info_window and request.selection == screen.sn_atom;
}

pub fn lost(event: *const c.XSelectionClearEvent) void {
    if (!can_replace) return;
    const screen: *const screens.Screen = startup.wScreenForWindow(event.window) orelse return;
    if (event.selection != screen.sn_atom) return;
    common.message(@src(), tr("another window manager is replacing us!"), .{});
    shutdown.Shutdown(.exit);
}
