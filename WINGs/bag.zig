//! WMBag: the C interface to a list of pointers sorted by a number, which may
//! be negative. Window Maker has its stacking order in there, with the topmost
//! window of each level.

const std = @import("std");
const cast = @import("cast").cast;
const common = @import("common.zig");
const gpa = common.gpa;

const Item = ?*anyopaque;

const Entry = struct {
    index: c_int,
    item: Item,

    fn order(index: c_int, entry: Entry) std.math.Order {
        return std.math.order(index, entry.index);
    }
};

const Bag = struct {
    entries: std.ArrayList(Entry) = .empty,

    /// Where the index is, or has to be inserted.
    fn position(bag: *const Bag, index: c_int) usize {
        return std.sort.lowerBound(Entry, bag.entries.items, index, Entry.order);
    }

    fn find(bag: *const Bag, index: c_int) ?usize {
        const i = bag.position(index);
        return if (i < bag.entries.items.len and bag.entries.items[i].index == index) i else null;
    }

    /// Returns the item at the position, which has to be in the bag.
    fn point(bag: *const Bag, iterator: *Iterator, i: ?usize) Item {
        iterator.* = if (i) |n| @fromBackingInt(@intCast(n + 1)) else .end;
        return if (i) |n| bag.entries.items[n].item else null;
    }
};

/// WMBagIterator: the position plus one, or NULL at the end.
const Iterator = enum(usize) {
    end = 0,
    _,

    fn get(iterator: Iterator) ?usize {
        return if (iterator == .end) null else @backingInt(iterator) - 1;
    }
};

export fn WMCreateBag() *Bag {
    const bag = gpa.create(Bag) catch common.oom();
    bag.* = .{};
    return bag;
}

export fn WMFreeBag(bag: *Bag) void {
    bag.entries.deinit(gpa);
    gpa.destroy(bag);
}

export fn WMEmptyBag(bag: *Bag) void {
    bag.entries.clearRetainingCapacity();
}

export fn WMGetFromBag(bag: *const Bag, index: c_int) Item {
    return bag.entries.items[bag.find(index) orelse return null].item;
}

/// NULL removes what is there.
export fn WMSetInBag(bag: *Bag, index: c_int, item: Item) void {
    const found = bag.find(index);
    if (item == null) {
        if (found) |i| _ = bag.entries.orderedRemove(i);
    } else if (found) |i| {
        bag.entries.items[i].item = item;
    } else {
        bag.entries.insert(gpa, bag.position(index), .{ .index = index, .item = item }) catch common.oom();
    }
}

export fn WMBagFirst(bag: *const Bag, iterator: *Iterator) Item {
    return bag.point(iterator, if (bag.entries.items.len > 0) 0 else null);
}

export fn WMBagLast(bag: *const Bag, iterator: *Iterator) Item {
    return bag.point(iterator, std.math.sub(usize, bag.entries.items.len, 1) catch null);
}

export fn WMBagNext(bag: *const Bag, iterator: *Iterator) Item {
    const i = iterator.get() orelse return null;
    return bag.point(iterator, if (i + 1 < bag.entries.items.len) i + 1 else null);
}

export fn WMBagPrevious(bag: *const Bag, iterator: *Iterator) Item {
    const i = iterator.get() orelse return null;
    return bag.point(iterator, std.math.sub(usize, @min(i, bag.entries.items.len), 1) catch null);
}

/// Starts at an index. The iterator is NULL if there is nothing.
export fn WMBagIteratorAtIndex(bag: *const Bag, index: c_int, iterator: *Iterator) Item {
    return bag.point(iterator, bag.find(index));
}

const testing = std.testing;

test "bag" {
    var values: [4]u8 = undefined;
    const bag = WMCreateBag();
    defer WMFreeBag(bag);
    var it: Iterator = undefined;
    try testing.expectEqual(null, WMBagLast(bag, &it));
    try testing.expectEqual(.end, it);
    WMSetInBag(bag, 3, &values[2]);
    WMSetInBag(bag, -1000, &values[0]);
    WMSetInBag(bag, 0, &values[3]);
    WMSetInBag(bag, 0, &values[1]);
    WMSetInBag(bag, 7, null);
    try testing.expectEqual(@as(Item, &values[1]), WMGetFromBag(bag, 0));
    try testing.expectEqual(null, WMGetFromBag(bag, 1));

    var item = WMBagFirst(bag, &it);
    for (values[0..3]) |*value| {
        try testing.expectEqual(@as(Item, value), item);
        item = WMBagNext(bag, &it);
    }
    try testing.expectEqual(.end, it);
    try testing.expectEqual(null, WMBagNext(bag, &it));
    try testing.expectEqual(@as(Item, &values[2]), WMBagLast(bag, &it));
    try testing.expectEqual(@as(Item, &values[1]), WMBagPrevious(bag, &it));

    try testing.expectEqual(null, WMBagIteratorAtIndex(bag, 1, &it));
    try testing.expectEqual(@as(Item, &values[1]), WMBagIteratorAtIndex(bag, 0, &it));
    WMSetInBag(bag, 0, null);
    try testing.expectEqual(null, WMGetFromBag(bag, 0));
    WMEmptyBag(bag);
    try testing.expectEqual(null, WMBagFirst(bag, &it));
}
