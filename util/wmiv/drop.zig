//! Files that other programs drop on our window.

const std = @import("std");
const common = @import("../common.zig");
const Protocol = @import("xdnd.zig").Protocol;
const c = common.c;
const gpa = common.gpa;

pub const Drop = struct {
    protocol: Protocol,
    stage: Stage = .idle,
    /// The program that drags
    source: c.Window = c.None,
    /// What we are going to ask for, or None if the program has nothing for us
    kind: c.Atom = c.None,
    accepted: bool = false,
    text: std.ArrayList(u8) = .empty,

    const Stage = enum {
        idle,
        entered,
        /// We asked for the data
        asked,
        /// It comes in parts
        receiving,
    };

    pub fn onMessage(drop: *Drop, event: *const c.XClientMessageEvent) void {
        const protocol = drop.protocol;
        const values = event.data.l;
        const source: c.Window = @bitCast(values[0]);
        if (event.message_type == protocol.atom(.XdndEnter)) {
            if (@as(c_ulong, @bitCast(values[1])) >> 24 < 3) return;
            drop.* = .{ .protocol = protocol, .source = source, .text = drop.text };
            // Up to three types are in the message
            if (values[1] & 1 == 0) {
                drop.choose(@ptrCast(values[2..5]));
            } else if (protocol.readAtoms(source, .XdndTypeList)) |types| {
                defer _ = c.XFree(types.ptr);
                drop.choose(types);
            }
            return;
        }
        if (drop.stage != .entered or source != drop.source) return;
        if (event.message_type == protocol.atom(.XdndLeave)) {
            drop.stage = .idle;
        } else if (event.message_type == protocol.atom(.XdndPosition)) {
            drop.accepted = drop.kind != c.None;
            // Whatever the program offers, we only copy: nobody deletes the original then. We want
            // to hear about each position, so there is no rectangle where the answer is the same
            protocol.send(source, .XdndStatus, if (drop.accepted) .{ 3, 0, 0, @bitCast(protocol.atom(.XdndActionCopy)) } else @splat(0));
        } else if (event.message_type == protocol.atom(.XdndDrop)) {
            if (!drop.accepted) return drop.finish();
            _ = c.XConvertSelection(protocol.display, protocol.atom(.XdndSelection), drop.kind, protocol.atom(.WMIV_DROP), protocol.window, c.CurrentTime);
            drop.stage = .asked;
        }
    }

    fn choose(drop: *Drop, types: []const c.Atom) void {
        drop.stage = .entered;
        for ([_]c.Atom{ drop.protocol.atom(.@"text/uri-list"), drop.protocol.atom(.@"text/plain") }) |usable| {
            if (std.mem.findScalar(c.Atom, types, usable) != null) {
                drop.kind = usable;
                return;
            }
        }
    }

    /// Returns the text when all of it is here. It is valid until the next event.
    pub fn onSelection(drop: *Drop, event: *const c.XSelectionEvent) ?[]const u8 {
        if (drop.stage != .asked or event.selection != drop.protocol.atom(.XdndSelection)) return null;
        drop.text.clearRetainingCapacity();
        if (event.property != c.None) switch (drop.read()) {
            .parts => {
                drop.stage = .receiving;
                return null;
            },
            .text, .nothing => {},
        };
        drop.finish();
        return drop.text.items;
    }

    /// Returns the text after its last part, which is empty.
    pub fn onProperty(drop: *Drop, event: *const c.XPropertyEvent) ?[]const u8 {
        if (drop.stage != .receiving or event.window != drop.protocol.window or
            event.atom != drop.protocol.atom(.WMIV_DROP) or event.state != c.PropertyNewValue) return null;
        const before = drop.text.items.len;
        if (drop.read() != .text or drop.text.items.len > before) return null;
        drop.finish();
        return drop.text.items;
    }

    /// Adds the property to the text and deletes it, so that the next part can come.
    fn read(drop: *Drop) enum { text, parts, nothing } {
        const protocol = drop.protocol;
        var kind: c.Atom = undefined;
        var bits: c_int = undefined;
        var count: c_ulong = undefined;
        var left: c_ulong = undefined;
        var data: ?[*]u8 = null;
        if (c.XGetWindowProperty(protocol.display, protocol.window, protocol.atom(.WMIV_DROP), 0, 0x1fffffff, c.True, c.AnyPropertyType, &kind, &bits, &count, &left, &data) != c.Success) return .nothing;
        defer _ = c.XFree(data);
        if (kind == protocol.atom(.INCR)) return .parts;
        if (kind == c.None) return .nothing;
        if (bits == 8) drop.text.appendSlice(gpa, data.?[0..count]) catch common.oom();
        return .text;
    }

    /// The program waits for this, also when we did not want the files.
    fn finish(drop: *Drop) void {
        drop.protocol.send(drop.source, .XdndFinished, @splat(0));
        drop.stage = .idle;
    }
};
