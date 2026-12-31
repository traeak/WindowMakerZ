//! Text that is copied from one program to another.

const std = @import("std");
const common = @import("common.zig");
const inputmethod = @import("inputmethod.zig");
const c = common.c;
const gpa = common.gpa;

/// More is cut off.
const longest = 16 * 1024;
/// Latin-1 grows when it becomes UTF-8.
pub const Buffer = [2 * longest]u8;

/// Of the last key or button.
pub var last_time: c.Time = c.CurrentTime;

fn atom(display: ?*c.Display, name: [*:0]const u8) c.Atom {
    return c.XInternAtom(display, name, c.False);
}

/// What is selected in the window can be pasted elsewhere.
pub fn own(display: *c.Display, window: c.Window) void {
    _ = c.XSetSelectionOwner(display, c.XA_PRIMARY, window, last_time);
}

/// The answer comes as an event, see receive().
pub fn request(display: *c.Display, window: c.Window) void {
    requestAs(display, window, atom(display, "UTF8_STRING"));
}

fn requestAs(display: ?*c.Display, window: c.Window, target: c.Atom) void {
    _ = c.XConvertSelection(display, c.XA_PRIMARY, target, atom(display, "WPREFS_SELECTION"), window, last_time);
}

/// The text of the answer, if there is any.
pub fn receive(answer: *const c.XSelectionEvent, buffer: *Buffer) ?[]const u8 {
    const display = answer.display;
    if (answer.property == c.None) {
        // Old programs know only this one
        if (answer.target != c.XA_STRING) requestAs(display, answer.requestor, c.XA_STRING);
        return null;
    }
    var kind: c.Atom = c.None;
    var format: c_int = 0;
    var length: c_ulong = 0;
    var left: c_ulong = 0;
    var data: ?[*]u8 = null;
    if (c.XGetWindowProperty(display, answer.requestor, answer.property, 0, longest / 4, c.True, c.AnyPropertyType, &kind, &format, &length, &left, &data) != c.Success) return null;
    const bytes = data orelse return null;
    defer _ = c.XFree(bytes);
    if (format != 8) return null;
    if (kind == c.XA_STRING) return inputmethod.fromLatin1(bytes[0..length], buffer);
    @memcpy(buffer[0..length], bytes[0..length]);
    return buffer[0..length];
}

/// Answers another program with this text.
pub fn send(wanted: *const c.XSelectionRequestEvent, text: []const u8) void {
    const display = wanted.display;
    const utf8 = atom(display, "UTF8_STRING");
    const targets = atom(display, "TARGETS");
    // Without one, it is an old program
    const property = if (wanted.property != c.None) wanted.property else wanted.target;
    var known = true;
    if (wanted.target == targets) {
        const types = [_]c.Atom{ targets, utf8, c.XA_STRING };
        _ = c.XChangeProperty(display, wanted.requestor, property, c.XA_ATOM, 32, c.PropModeReplace, @ptrCast(&types), types.len);
    } else if (wanted.target == utf8) {
        _ = c.XChangeProperty(display, wanted.requestor, property, utf8, 8, c.PropModeReplace, text.ptr, @intCast(text.len));
    } else if (wanted.target == c.XA_STRING) {
        const buffer = gpa.alloc(u8, text.len) catch common.oom();
        defer gpa.free(buffer);
        const latin = inputmethod.toLatin1(text, buffer);
        _ = c.XChangeProperty(display, wanted.requestor, property, c.XA_STRING, 8, c.PropModeReplace, latin.ptr, @intCast(latin.len));
    } else known = false;

    var event = std.mem.zeroes(c.XEvent);
    event.xselection = .{
        .type = c.SelectionNotify,
        .display = display,
        .requestor = wanted.requestor,
        .selection = wanted.selection,
        .target = wanted.target,
        .property = if (known) property else c.None,
        .time = wanted.time,
    };
    _ = c.XSendEvent(display, wanted.requestor, c.False, c.NoEventMask, &event);
}
