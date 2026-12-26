//! What both sides of drag and drop share: the protocol XDND, version 3.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;

pub const version = 3;

pub const Name = enum {
    XdndAware,
    XdndEnter,
    XdndLeave,
    XdndDrop,
    XdndPosition,
    XdndStatus,
    XdndActionCopy,
    XdndSelection,
    XdndFinished,
    XdndTypeList,
    INCR,
    /// Where we get the data
    WMIV_DROP,
    @"text/uri-list",
    @"text/plain",
};

pub const Protocol = struct {
    display: *c.Display,
    /// Ours
    window: c.Window,
    atoms: std.EnumArray(Name, c.Atom),

    pub fn init(display: *c.Display, window: c.Window) Protocol {
        var atoms: std.EnumArray(Name, c.Atom) = undefined;
        for (std.enums.values(Name)) |name| atoms.set(name, c.XInternAtom(display, @tagName(name), c.False));
        return .{ .display = display, .window = window, .atoms = atoms };
    }

    pub fn atom(protocol: Protocol, name: Name) c.Atom {
        return protocol.atoms.get(name);
    }

    /// Says to other programs that they can drop files on our window.
    pub fn announce(protocol: Protocol) void {
        const number: c_ulong = version;
        _ = c.XChangeProperty(protocol.display, protocol.window, protocol.atom(.XdndAware), c.XA_ATOM, 32, c.PropModeReplace, @ptrCast(&number), 1);
    }

    /// The first value is always our window.
    pub fn send(protocol: Protocol, window: c.Window, name: Name, values: [4]c_long) void {
        var event = std.mem.zeroes(c.XEvent);
        event.xclient = .{
            .type = c.ClientMessage,
            .window = window,
            .message_type = protocol.atom(name),
            .format = 32,
            .data = .{ .l = .{ @bitCast(protocol.window), values[0], values[1], values[2], values[3] } },
        };
        _ = c.XSendEvent(protocol.display, window, c.False, 0, &event);
    }

    /// The caller frees them with XFree().
    pub fn readAtoms(protocol: Protocol, window: c.Window, name: Name) ?[]c.Atom {
        var kind: c.Atom = undefined;
        var bits: c_int = undefined;
        var count: c_ulong = undefined;
        var left: c_ulong = undefined;
        var data: ?[*]u8 = null;
        // Without the window nothing is written there
        if (c.XGetWindowProperty(protocol.display, window, protocol.atom(name), 0, 0x8000000, c.False, c.XA_ATOM, &kind, &bits, &count, &left, @ptrCast(&data)) != c.Success) return null;
        const first = data orelse return null;
        if (kind == c.XA_ATOM and bits == 32 and count > 0) return @as([*]c.Atom, @ptrCast(@alignCast(first)))[0..count];
        _ = c.XFree(first);
        return null;
    }
};
