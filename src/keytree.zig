//! All shortcuts as a tree. Each level is one key of a sequence, so sequences that begin
//! with the same keys share them. The types are in keytree.h.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;

/// The first keys.
export var wKeyTreeRoot: ?*c.WKeyNode = null;

/// The key among those that are possible next to `first`, or NULL.
export fn wKeyTreeFind(first: ?*c.WKeyNode, modifier: c_uint, key: c.KeyCode) ?*c.WKeyNode {
    var next = first;
    while (next) |node| : (next = node.next_sibling) {
        if (node.modifier == modifier and node.keycode == key) return node;
    }
    return null;
}

/// Adds what is missing of the sequence. Returns the last key, or NULL if there is none.
export fn wKeyTreeInsert(root: *?*c.WKeyNode, modifiers: [*]const c_uint, keys: [*]const c.KeyCode, count: c_int) ?*c.WKeyNode {
    if (count <= 0) return null;
    const length: usize = @intCast(count);
    var parent: ?*c.WKeyNode = null;
    for (modifiers[0..length], keys[0..length]) |modifier, key| {
        const first: ?*c.WKeyNode = if (parent) |above| above.first_child else root.*;
        parent = wKeyTreeFind(first, modifier, key) orelse new: {
            const node = gpa.create(c.WKeyNode) catch common.oom();
            node.* = std.mem.zeroInit(c.WKeyNode, .{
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
export fn wKeyTreeDestroy(first: ?*c.WKeyNode) void {
    var next_node = first;
    while (next_node) |node| {
        next_node = node.next_sibling;
        wKeyTreeDestroy(node.first_child);
        var next_action: ?*c.WKeyAction = node.actions;
        while (next_action) |action| {
            next_action = action.next;
            gpa.destroy(action);
        }
        gpa.destroy(node);
    }
}

/// One more thing that the key does, after the others. The caller has to fill it in.
export fn wKeyNodeAddAction(node: *c.WKeyNode, kind: c.WKeyActionType) *c.WKeyAction {
    const action = gpa.create(c.WKeyAction) catch common.oom();
    action.* = std.mem.zeroInit(c.WKeyAction, .{ .type = kind });
    if (@as(?*c.WKeyAction, node.actions)) |first| {
        var last = first;
        while (@as(?*c.WKeyAction, last.next)) |later| last = later;
        last.next = action;
    } else node.actions = action;
    return action;
}
