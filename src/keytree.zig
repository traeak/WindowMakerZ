//! All shortcuts as a tree. Each level is one key of a sequence, so sequences that begin
//! with the same keys share them.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;

/// One key of a sequence. Only the last one does something.
pub const Node = extern struct {
    modifier: c_uint = 0,
    keycode: c.KeyCode = 0,
    /// Null if more keys have to come.
    actions: [*c]Action = null,
    parent: [*c]Node = null,
    /// The first of the keys that can come next.
    first_child: [*c]Node = null,
    /// Another key that is possible instead of this one.
    next_sibling: [*c]Node = null,
};

/// A key can do several things.
pub const Action = extern struct {
    type: Kind,
    u: extern union {
        /// One of keybindings.zig.
        wkbd_idx: c_int,
        /// A WMenu and its WMenuEntry.
        menu: extern struct {
            menu: ?*anyopaque = null,
            entry: ?*anyopaque = null,
        },
    },
    next: [*c]Action = null,

    pub const Kind = enum(c_uint) { command, menu };
};

/// The first keys.
pub var tree: ?*Node = null;

/// The key among those that are possible next to `first`, or NULL.
pub fn find(first: ?*Node, modifier: c_uint, key: c.KeyCode) ?*Node {
    var next = first;
    while (next) |node| : (next = node.next_sibling) {
        if (node.modifier == modifier and node.keycode == key) return node;
    }
    return null;
}

/// Adds what is missing of the sequence. Returns the last key, or NULL if there is none.
pub fn wKeyTreeInsert(root: *?*Node, modifiers: [*]const c_uint, keys: [*]const c.KeyCode, count: c_int) ?*Node {
    if (count <= 0) return null;
    const length: usize = @intCast(count);
    var parent: ?*Node = null;
    for (modifiers[0..length], keys[0..length]) |modifier, key| {
        const first: ?*Node = if (parent) |above| above.first_child else root.*;
        parent = find(first, modifier, key) orelse new: {
            const node = gpa.create(Node) catch common.oom();
            node.* = std.mem.zeroInit(Node, .{
                .modifier = modifier,
                .keycode = key,
                .parent = parent,
                .next_sibling = first,
            });
            if (parent) |above| above.first_child = node else root.* = node;
            break :new node;
        };
    }
    return parent;
}

/// Frees the key, those next to it that come later, and all below them.
pub fn wKeyTreeDestroy(first: ?*Node) void {
    var next_node = first;
    while (next_node) |node| {
        next_node = node.next_sibling;
        wKeyTreeDestroy(node.first_child);
        var next_action: ?*Action = node.actions;
        while (next_action) |action| {
            next_action = action.next;
            gpa.destroy(action);
        }
        gpa.destroy(node);
    }
}

/// One more thing that the key does, after the others. The caller has to fill it in.
pub fn wKeyNodeAddAction(node: *Node, kind: Action.Kind) *Action {
    const action = gpa.create(Action) catch common.oom();
    action.* = std.mem.zeroInit(Action, .{ .type = kind });
    if (@as(?*Action, node.actions)) |first| {
        var last = first;
        while (@as(?*Action, last.next)) |later| last = later;
        last.next = action;
    } else node.actions = action;
    return action;
}
