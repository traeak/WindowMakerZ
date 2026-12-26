//! Gives a copy of the picture to other programs, as PNG and as JPEG.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;
const gpa = common.gpa;

/// Larger pictures are sent in parts of this size.
const part_size = 65536;

const Format = struct {
    name: [:0]const u8,
    target: c.Atom = c.None,
    data: []const u8 = &.{},
};

/// A picture that is sent in parts.
const Transfer = struct {
    requestor: c.Window,
    property: c.Atom,
    target: c.Atom,
    /// Our own copy
    data: []const u8,
    sent: usize = 0,
};

pub const Clipboard = struct {
    display: *c.Display,
    window: c.Window,
    selection: c.Atom,
    targets: c.Atom,
    incr: c.Atom,
    formats: [2]Format = .{ .{ .name = "PNG" }, .{ .name = "JPEG" } },
    transfers: std.ArrayList(Transfer) = .empty,

    pub fn init(display: *c.Display, window: c.Window) Clipboard {
        var clipboard: Clipboard = .{
            .display = display,
            .window = window,
            .selection = c.XInternAtom(display, "CLIPBOARD", c.False),
            .targets = c.XInternAtom(display, "TARGETS", c.False),
            .incr = c.XInternAtom(display, "INCR", c.False),
        };
        for (&clipboard.formats, [_][:0]const u8{ "image/png", "image/jpeg" }) |*format, target|
            format.target = c.XInternAtom(display, target, c.False);
        return clipboard;
    }

    pub fn copy(clipboard: *Clipboard, image: *c.RImage) void {
        clipboard.forget();
        for (&clipboard.formats) |*format| {
            var data: [*c]u8 = undefined;
            var size: usize = undefined;
            if (c.RSaveRawImage(image, format.name, &data, &size) == 0) {
                _ = c.fprintf(c.stderr, "Error: failed to convert image to %s\n", format.name.ptr);
                return clipboard.forget();
            }
            format.data = data[0..size];
        }
        _ = c.XSetSelectionOwner(clipboard.display, clipboard.selection, clipboard.window, c.CurrentTime);
        if (c.XGetSelectionOwner(clipboard.display, clipboard.selection) != clipboard.window) {
            _ = c.fputs("Error: failed to own clipboard selection\n", c.stderr);
            clipboard.forget();
        }
    }

    /// Another program has the clipboard now. What is being sent goes on.
    pub fn forget(clipboard: *Clipboard) void {
        for (&clipboard.formats) |*format| {
            gpa.free(format.data);
            format.data = &.{};
        }
    }

    pub fn answer(clipboard: *Clipboard, request: *const c.XSelectionRequestEvent) void {
        // Old programs do not name a property
        const property = if (request.property != c.None) request.property else request.target;
        var event = std.mem.zeroes(c.XEvent);
        event.xselection = .{
            .type = c.SelectionNotify,
            .requestor = request.requestor,
            .selection = request.selection,
            .target = request.target,
            .time = request.time,
            .property = if (clipboard.send(request, property)) property else c.None,
        };
        _ = c.XSendEvent(clipboard.display, request.requestor, c.False, 0, &event);
        _ = c.XFlush(clipboard.display);
    }

    fn send(clipboard: *Clipboard, request: *const c.XSelectionRequestEvent, property: c.Atom) bool {
        if (request.target == clipboard.targets) {
            var targets: [clipboard.formats.len]c.Atom = undefined;
            var count: c_int = 0;
            for (clipboard.formats) |format| if (format.data.len > 0) {
                targets[@intCast(count)] = format.target;
                count += 1;
            };
            _ = c.XChangeProperty(clipboard.display, request.requestor, property, c.XA_ATOM, 32, c.PropModeReplace, @ptrCast(&targets), count);
            return true;
        }
        const data = for (clipboard.formats) |format| {
            if (format.target == request.target) break format.data;
        } else return false;
        if (data.len == 0) return false;
        if (data.len <= part_size) {
            clipboard.write(request.requestor, property, request.target, data);
            return true;
        }

        // It may have started again
        var i = clipboard.transfers.items.len;
        while (i > 0) {
            i -= 1;
            const other = clipboard.transfers.items[i];
            if (other.requestor == request.requestor and other.property == property) clipboard.end(i);
        }
        clipboard.transfers.append(gpa, .{
            .requestor = request.requestor,
            .property = property,
            .target = request.target,
            .data = gpa.dupe(u8, data) catch common.oom(),
        }) catch common.oom();
        // It deletes the property when it wants the first part
        _ = c.XSelectInput(clipboard.display, request.requestor, c.PropertyChangeMask | c.StructureNotifyMask);
        const size: c_ulong = data.len;
        _ = c.XChangeProperty(clipboard.display, request.requestor, property, clipboard.incr, 32, c.PropModeReplace, @ptrCast(&size), 1);
        return true;
    }

    fn write(clipboard: Clipboard, window: c.Window, property: c.Atom, target: c.Atom, data: []const u8) void {
        _ = c.XChangeProperty(clipboard.display, window, property, target, 8, c.PropModeReplace, data.ptr, @intCast(data.len));
    }

    /// After a part was read. An empty one is the end.
    pub fn onProperty(clipboard: *Clipboard, event: *const c.XPropertyEvent) void {
        if (event.state != c.PropertyDelete) return;
        for (clipboard.transfers.items, 0..) |*transfer, i| {
            if (transfer.requestor != event.window or transfer.property != event.atom) continue;
            const left = transfer.data[transfer.sent..];
            const part = left[0..@min(left.len, part_size)];
            clipboard.write(transfer.requestor, transfer.property, transfer.target, part);
            transfer.sent += part.len;
            if (part.len == 0) clipboard.end(i);
            return;
        }
    }

    pub fn onDestroyed(clipboard: *Clipboard, window: c.Window) void {
        var i = clipboard.transfers.items.len;
        while (i > 0) {
            i -= 1;
            if (clipboard.transfers.items[i].requestor == window) clipboard.end(i);
        }
    }

    fn end(clipboard: *Clipboard, index: usize) void {
        const transfer = clipboard.transfers.orderedRemove(index);
        gpa.free(transfer.data);
        for (clipboard.transfers.items) |other| if (other.requestor == transfer.requestor) return;
        _ = c.XSelectInput(clipboard.display, transfer.requestor, c.NoEventMask);
    }
};
