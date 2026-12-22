//! WMTreeNode: what wmmenugen needs to build a menu.

const std = @import("std");
const cast = @import("cast").cast;
const common = @import("common.zig");
const gpa = common.gpa;

const Item = ?*anyopaque;
const MatchDataProc = fn (Item, Item) callconv(.c) c_int;
const CompareDataProc = fn (*const *Node, *const *Node) callconv(.c) c_int;
const WalkProc = fn (*Node, Item) callconv(.c) void;

const Node = struct {
    data: Item,
    depth: c_int = 0,
    leaves: std.ArrayList(*Node) = .empty,

    fn setDepth(node: *Node, depth: c_int) void {
        node.depth = depth;
        for (node.leaves.items) |leaf| leaf.setDepth(depth + 1);
    }

    fn destroy(node: *Node) void {
        for (node.leaves.items) |leaf| leaf.destroy();
        node.leaves.deinit(gpa);
        gpa.destroy(node);
    }
};

export fn WMCreateTreeNode(data: Item) *Node {
    const node = gpa.create(Node) catch common.oom();
    node.* = .{ .data = data };
    return node;
}

export fn WMAddItemToTree(parent: *Node, data: Item) *Node {
    return WMAddNodeToTree(parent, WMCreateTreeNode(data));
}

export fn WMAddNodeToTree(parent: *Node, node: *Node) *Node {
    node.setDepth(parent.depth + 1);
    parent.leaves.append(gpa, node) catch common.oom();
    return node;
}

export fn WMGetDataForTreeNode(node: *const Node) Item {
    return node.data;
}

/// The root has depth 0.
export fn WMGetTreeNodeDepth(node: *const Node) c_int {
    return node.depth;
}

/// Sorts the leaves of each node. The function gets pointers to the pointers.
export fn WMSortTree(node: *Node, compare: *const CompareDataProc) void {
    std.mem.sort(*Node, node.leaves.items, compare, struct {
        fn lessThan(f: *const CompareDataProc, a: *Node, b: *Node) bool {
            return f(&a, &b) < 0;
        }
    }.lessThan);
    for (node.leaves.items) |leaf| WMSortTree(leaf, compare);
}

/// Returns the first node that matches, and is at most `limit` levels down.
export fn WMFindInTreeWithDepthLimit(node: *Node, match: *const MatchDataProc, cdata: Item, limit: c_int) ?*Node {
    if (match(node.data, cdata) != 0) return node;
    if (limit <= 0) return null;
    for (node.leaves.items) |leaf| {
        if (WMFindInTreeWithDepthLimit(leaf, match, cdata, limit - 1)) |found| return found;
    }
    return null;
}

/// Calls the function for each node, before its leaves or after them.
export fn WMTreeWalk(node: *Node, walk: *const WalkProc, data: Item, node_first: c_int) void {
    if (node_first != 0) walk(node, data);
    for (node.leaves.items) |leaf| WMTreeWalk(leaf, walk, data, node_first);
    if (node_first == 0) walk(node, data);
}

const testing = std.testing;

const callbacks = struct {
    fn text(item: Item) []const u8 {
        return std.mem.span(@as([*:0]const u8, @ptrCast(item.?)));
    }

    fn compare(a: *const *Node, b: *const *Node) callconv(.c) c_int {
        return if (std.mem.lessThan(u8, text(a.*.data), text(b.*.data))) -1 else 1;
    }

    fn match(item: Item, cdata: Item) callconv(.c) c_int {
        return @intFromBool(std.mem.eql(u8, text(item), text(cdata)));
    }

    fn collect(node: *Node, data: Item) callconv(.c) void {
        const w: *std.Io.Writer = @ptrCast(@alignCast(data.?));
        w.print("{d}{s}", .{ WMGetTreeNodeDepth(node), text(WMGetDataForTreeNode(node)) }) catch unreachable;
    }
};

test "tree" {
    const s = struct {
        fn item(text: [:0]const u8) Item {
            return @constCast(text.ptr);
        }
    }.item;
    const root = WMCreateTreeNode(s("r"));
    defer root.destroy();
    _ = WMAddItemToTree(root, s("c"));
    const b = WMCreateTreeNode(s("b"));
    _ = WMAddItemToTree(b, s("y"));
    _ = WMAddItemToTree(b, s("x"));
    try testing.expectEqual(b, WMAddNodeToTree(root, b));
    WMSortTree(root, &callbacks.compare);

    var buffer: [32]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    WMTreeWalk(root, &callbacks.collect, &w, 1);
    try testing.expectEqualStrings("0r1b2x2y1c", w.buffered());
    w.end = 0;
    WMTreeWalk(root, &callbacks.collect, &w, 0);
    try testing.expectEqualStrings("2x2y1b1c0r", w.buffered());

    try testing.expectEqual(b, WMFindInTreeWithDepthLimit(root, &callbacks.match, s("b"), 1));
    try testing.expectEqual(null, WMFindInTreeWithDepthLimit(root, &callbacks.match, s("x"), 1));
}
