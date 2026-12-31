//! Shows the backgrounds for the window manager if its workspaces have different ones. It writes
//! messages to our standard input:
//!
//!   S, a workspace and a texture   the background of this workspace
//!   U and a workspace              it has none of its own any more
//!   C and a workspace              shows the background of this workspace
//!   V and workspaces               shows the background of one on each monitor
//!   P and folders                  where the pictures are
//!   M and numbers                  the size of the screen, and the places of the monitors
//!   K                              ends
//!
//! Each starts with its length. The length and the workspace have four digits. Workspace 0 has
//! the background for all that have no other one.

const std = @import("std");
const base = @import("base");
const common = @import("../common.zig");
const show = @import("show.zig").show;
const showSeveral = @import("show.zig").showSeveral;
const Texture = @import("texture.zig").Texture;
const View = @import("view.zig").View;
const c = common.c;

const digits = 4;

const Helper = struct {
    view: *View,
    /// From the last message about them
    dirs: [*:0]const u8,
    has_own_dirs: bool = false,
    textures: [c.MAX_WORKSPACES + 1]?*Texture = @splat(null),
    /// So many may still fail.
    failures: u8 = 4,

    fn handle(helper: *Helper, message: [:0]const u8) error{Ended}!void {
        const kind = message[0];
        switch (kind) {
            'K' => return error.Ended,
            'P' => {
                const dirs = base.dupe(message[1..]);
                if (helper.has_own_dirs) common.gpa.free(std.mem.span(helper.dirs));
                helper.dirs = dirs;
                helper.has_own_dirs = true;
                return;
            },
            'V' => return helper.showEach(message[1..]),
            'M' => return if (helper.view.setMonitors(message[1..])) helper.makeAgain(),
            else => {},
        }
        const number = numberIn(message[1..]);
        if (number < 0 or number >= helper.textures.len) {
            return common.warning(@src(), "received message with invalid workspace number %i", .{number});
        }
        const texture = &helper.textures[@intCast(number)];
        switch (kind) {
            'S' => helper.set(texture, if (message.len > 1 + digits) message.ptr + 1 + digits else ""),
            'U' => {
                helper.leave(texture.*);
                texture.* = null;
            },
            'C' => if (helper.textureOf(number)) |known| show(helper.view, known),
            else => common.warning(@src(), "unknown message received", .{}),
        }
    }

    fn textureOf(helper: *const Helper, number: c_int) ?*const Texture {
        if (number < 0 or number >= helper.textures.len) return null;
        return helper.textures[@intCast(number)] orelse helper.textures[0];
    }

    /// The workspaces are in the order of the monitors.
    fn showEach(helper: *const Helper, text: []const u8) void {
        const textures = common.gpa.alloc(?*const Texture, helper.view.monitors.len) catch common.oom();
        defer common.gpa.free(textures);
        var parts = std.mem.tokenizeScalar(u8, text, ' ');
        for (textures) |*texture| {
            texture.* = helper.textureOf(std.fmt.parseInt(c_int, parts.next() orelse "", 10) catch -1);
        }
        for (textures) |texture| {
            if (texture != textures[0]) return showSeveral(helper.view, textures);
        }
        if (textures[0]) |known| show(helper.view, known);
    }

    /// The pictures were made for other monitors.
    fn makeAgain(helper: *Helper) void {
        const old = helper.textures;
        helper.textures = @splat(null);
        for (old, &helper.textures) |maybe, *place| {
            const texture = maybe orelse continue;
            helper.set(place, texture.text);
            // The file may be gone
            if (place.* == null) place.* = texture else helper.leave(texture);
        }
    }

    /// Keeps the old one if the new one is wrong.
    fn set(helper: *Helper, place: *?*Texture, text: [*:0]const u8) void {
        const texture = helper.find(text) orelse Texture.create(helper.view, helper.dirs, text) orelse return;
        texture.users += 1;
        helper.leave(place.*);
        place.* = texture;
    }

    fn find(helper: *const Helper, text: [*:0]const u8) ?*Texture {
        for (helper.textures) |maybe| if (maybe) |texture| if (std.mem.orderZ(u8, texture.text, text) == .eq) return texture;
        return null;
    }

    fn leave(helper: *const Helper, maybe: ?*Texture) void {
        const texture = maybe orelse return;
        texture.users -= 1;
        if (texture.users == 0) texture.destroy(helper.view);
    }

    fn failed(helper: *Helper) error{Failed}!void {
        common.err(@src(), "error reading message from Window Maker", .{});
        helper.failures -= 1;
        if (helper.failures > 0) return;
        common.fatal(@src(), "quitting", .{});
        return error.Failed;
    }
};

/// Until the window manager ends, or tells us to.
pub fn run(view: *View, dirs: [*:0]const u8) error{Failed}!void {
    var helper: Helper = .{ .view = view, .dirs = dirs };
    var buffer: [10000]u8 = undefined;
    while (true) {
        read(buffer[0..digits]) catch |e| switch (e) {
            error.Ended => return,
            error.Unreadable => {
                try helper.failed();
                continue;
            },
        };
        const length = numberIn(buffer[0..digits]);
        if (length < 0) {
            common.fatal(@src(), "received invalid size %d for message from WindowMaker", .{length});
            return error.Failed;
        }
        if (length == 0) {
            common.err(@src(), "received 0-sized message from WindowMaker, trying to continue", .{});
            continue;
        }
        const end: usize = @intCast(length);
        read(buffer[0..end]) catch |e| switch (e) {
            error.Ended => return,
            error.Unreadable => {
                try helper.failed();
                continue;
            },
        };
        buffer[end] = 0;
        helper.handle(buffer[0..end :0]) catch return;
    }
}

fn read(into: []u8) error{ Ended, Unreadable }!void {
    var rest = into;
    while (rest.len > 0) {
        const count = c.read(c.STDIN_FILENO, rest.ptr, rest.len);
        if (count < 0) return error.Unreadable;
        if (count == 0) return error.Ended;
        rest = rest[@intCast(count)..];
    }
}

/// At the start. It is 0 if there is none.
fn numberIn(text: []const u8) c_int {
    var number: [digits + 1]u8 = @splat(0);
    const length = @min(text.len, digits);
    @memcpy(number[0..length], text[0..length]);
    return c.atoi(&number);
}
