//! Text that is copied from one program to another.

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const c = common.c;
const gpa = common.gpa;
const events = @import("events.zig");
const global = @import("../global.zig");
const inputmethod = @import("inputmethod.zig");
const screens = @import("../screen.zig");
const wAtom = @import("properties.zig").wAtom;

// For our dialogs

/// More is cut off.
const longest = 16 * 1024;
/// Latin-1 grows when it becomes UTF-8.
pub const Buffer = [2 * longest]u8;

/// What is selected in the window can be pasted elsewhere.
pub fn own(window: c.Window) void {
    _ = c.XSetSelectionOwner(display.dpy, c.XA_PRIMARY, window, global.timestamp.last_event);
}

/// The answer comes as an event, see receive().
pub fn request(window: c.Window) void {
    requestAs(window, wAtom("UTF8_STRING"));
}

fn requestAs(window: c.Window, target: c.Atom) void {
    _ = c.XConvertSelection(display.dpy, c.XA_PRIMARY, target, wAtom("WM_DIALOG_SELECTION"), window, global.timestamp.last_event);
}

/// The text for a SelectionNotify event, if there is any.
pub fn receive(event: *const events.Event, buffer: *Buffer) ?[]const u8 {
    const answer = &event.x11.xselection;
    if (answer.property == c.None) {
        // Old programs know only this one
        if (answer.target != c.XA_STRING) requestAs(event.window, c.XA_STRING);
        return null;
    }
    var kind: c.Atom = c.None;
    var format: c_int = 0;
    var length: c_ulong = 0;
    var left: c_ulong = 0;
    var data: ?[*]u8 = null;
    if (c.XGetWindowProperty(display.dpy, event.window, answer.property, 0, longest / 4, c.True, c.AnyPropertyType, &kind, &format, &length, &left, &data) != c.Success) return null;
    const bytes = data orelse return null;
    defer _ = c.XFree(bytes);
    if (format != 8) return null;
    if (kind == c.XA_STRING) return inputmethod.fromLatin1(bytes[0..length], buffer);
    @memcpy(buffer[0..length], bytes[0..length]);
    return buffer[0..length];
}

/// Answers a SelectionRequest event with this text.
pub fn send(event: *const events.Event, text: []const u8) void {
    const wanted = &event.x11.xselectionrequest;
    const utf8 = wAtom("UTF8_STRING");
    const targets = wAtom("TARGETS");
    // Without one, it is an old program
    const property = if (wanted.property != c.None) wanted.property else wanted.target;
    var known = true;
    if (wanted.target == targets) {
        const types = [_]c.Atom{ targets, utf8, c.XA_STRING };
        _ = c.XChangeProperty(display.dpy, wanted.requestor, property, c.XA_ATOM, 32, c.PropModeReplace, @ptrCast(&types), types.len);
    } else if (wanted.target == utf8) {
        _ = c.XChangeProperty(display.dpy, wanted.requestor, property, utf8, 8, c.PropModeReplace, text.ptr, @intCast(text.len));
    } else if (wanted.target == c.XA_STRING) {
        const buffer = gpa.alloc(u8, text.len) catch common.oom();
        defer gpa.free(buffer);
        const latin = inputmethod.toLatin1(text, buffer);
        _ = c.XChangeProperty(display.dpy, wanted.requestor, property, c.XA_STRING, 8, c.PropModeReplace, latin.ptr, @intCast(latin.len));
    } else {
        known = false;
    }
    events.answerSelection(wanted, if (known) property else c.None);
}

// For commands

/// What is selected anywhere, or else what an old program has left behind. NULL if
/// there is nothing. Free it with free().
pub fn wSelectedText(screen: *const screens.Screen) ?[*:0]u8 {
    if (askOwner(screen)) |text| return text;
    var size: c_int = 0;
    const data: [*:0]u8 = c.XFetchBuffer(display.dpy, &size, 0) orelse return null;
    defer _ = c.XFree(data);
    return common.copyText(data);
}

/// Old programs exchange text with these. They can turn them only if there are all.
pub fn wCreateCutBuffers() void {
    // XStoreBuffer() uses this one too
    const root = c.XRootWindow(display.dpy, 0);
    var count: c_int = 0;
    const properties: ?[*]c.Atom = c.XListProperties(display.dpy, root, &count);
    defer if (properties) |list| {
        _ = c.XFree(list);
    };
    const known: []const c.Atom = if (properties) |list| list[0..@intCast(count)] else &.{};
    for ([_]c.Atom{
        c.XA_CUT_BUFFER0, c.XA_CUT_BUFFER1, c.XA_CUT_BUFFER2, c.XA_CUT_BUFFER3,
        c.XA_CUT_BUFFER4, c.XA_CUT_BUFFER5, c.XA_CUT_BUFFER6, c.XA_CUT_BUFFER7,
    }, 0..) |buffer, i| {
        if (std.mem.findScalar(c.Atom, known, buffer) == null) _ = c.XStoreBuffer(display.dpy, "", 0, @intCast(i));
    }
}

fn askOwner(screen: *const screens.Screen) ?[*:0]u8 {
    const window = screen.info_window;
    const property = wAtom("CLIPBOARD");
    _ = c.XDeleteProperty(display.dpy, window, property);
    _ = c.XConvertSelection(display.dpy, c.XA_PRIMARY, c.XA_STRING, property, window, c.CurrentTime);

    // The owner may never answer
    var event: events.Event = undefined;
    if (!events.wTakeEventWithin(1000, c.SelectionNotify, window, &event)) {
        common.warning(@src(), "selection retrieval timed out", .{});
        return null;
    }
    // Nobody has selected anything, or it is no text
    if (event.x11.xselection.property == c.None) return null;

    var kind: c.Atom = c.None;
    var format: c_int = 0;
    var length: c_ulong = 0;
    var left: c_ulong = 0;
    var data: ?[*:0]u8 = null;
    if (c.XGetWindowProperty(display.dpy, window, property, 0, 1024, c.False, c.XA_STRING, &kind, &format, &length, &left, @ptrCast(&data)) != c.Success) return null;
    defer if (data) |text| {
        _ = c.XFree(text);
    };
    if (kind != c.XA_STRING or format != 8) {
        common.warning(@src(), "invalid data in text selection", .{});
        return null;
    }
    return common.copyText(data orelse return null);
}
