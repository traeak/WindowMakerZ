//! All shortcuts as a tree. Each level is one key of a sequence, so sequences that begin
//! with the same keys share them.

const std = @import("std");
const common = @import("common.zig");
const keybindings = @import("keybindings.zig");
const menus = @import("menu.zig");
const gpa = common.gpa;
const Key = keybindings.Key;

/// One key of a sequence. Only the last one does something.
pub const Node = struct {
    key: Key,
    /// All that it does, in this order. None if more keys have to come.
    actions: std.ArrayList(Action) = .empty,
    parent: ?*Node,
    /// The first of the keys that can come next.
    first_child: ?*Node = null,
    /// Another key that is possible instead of this one.
    next_sibling: ?*Node,
};

pub const Action = union(enum) {
    /// One of keybindings.zig.
    command: c_int,
    menu: struct { menu: *menus.Menu, entry: *menus.Entry },
};

/// The first keys.
pub var tree: ?*Node = null;

/// The key among those that are possible next to `first`, or null.
pub fn find(first: ?*Node, key: Key) ?*Node {
    var next = first;
    while (next) |node| : (next = node.next_sibling) {
        if (std.meta.eql(node.key, key)) return node;
    }
    return null;
}

/// One more thing that the last of these keys does. Nothing happens if there are no keys.
pub fn insert(keys: []const Key, action: Action) void {
    var parent: ?*Node = null;
    for (keys) |key| {
        const first = if (parent) |above| &above.first_child else &tree;
        parent = find(first.*, key) orelse new: {
            const node = gpa.create(Node) catch common.oom();
            node.* = .{ .key = key, .parent = parent, .next_sibling = first.* };
            first.* = node;
            break :new node;
        };
    }
    const last = parent orelse return;
    last.actions.append(gpa, action) catch common.oom();
}

pub fn clear() void {
    destroy(tree);
    tree = null;
}

/// The key, those next to it that come later, and all below them.
fn destroy(first: ?*Node) void {
    var next = first;
    while (next) |node| {
        next = node.next_sibling;
        destroy(node.first_child);
        node.actions.deinit(gpa);
        gpa.destroy(node);
    }
}
