//! WMArray: the C interface to an ArrayList of pointers.
//!
//! Callbacks may modify the array they are called for, so the loops below look
//! at the list again after each call.

const std = @import("std");
const cast = @import("cast").cast;
const memory = @import("memory.zig");
const gpa = memory.gpa;

const Item = ?*anyopaque;
const FreeDataProc = fn (Item) callconv(.c) void;
const MatchDataProc = fn (Item, Item) callconv(.c) c_int;
const CompareDataProc = fn (*const Item, *const Item) callconv(.c) c_int;

const not_found = -1; // WANotFound

const Array = struct {
    list: std.ArrayList(Item),
    destructor: ?*const FreeDataProc,

    fn insert(array: *Array, index: usize, item: Item) void {
        array.list.insert(gpa, index, item) catch memory.oom();
    }

    fn delete(array: *Array, index: usize) void {
        if (array.destructor) |destroy| destroy(array.list.items[index]);
        if (index < array.list.items.len) _ = array.list.orderedRemove(index);
    }

    fn find(array: *const Array, match: ?*const MatchDataProc, cdata: Item) ?usize {
        const matches = match orelse return std.mem.findScalar(Item, array.list.items, cdata);
        var i: usize = 0;
        while (i < array.list.items.len) : (i += 1) {
            if (matches(array.list.items[i], cdata) != 0) return i;
        }
        return null;
    }
};

/// The index as usize, or null when it is not below the limit.
fn checked(index: c_int, limit: usize) ?usize {
    return if (index >= 0 and index < limit) cast(usize, index) else null;
}

export fn WMCreateArray(size: c_int) *Array {
    return WMCreateArrayWithDestructor(size, null);
}

export fn WMCreateArrayWithDestructor(size: c_int, destructor: ?*const FreeDataProc) *Array {
    const array = gpa.create(Array) catch memory.oom();
    const list = std.ArrayList(Item).initCapacity(gpa, cast(usize, @max(size, 0))) catch memory.oom();
    array.* = .{ .list = list, .destructor = destructor };
    return array;
}

/// The copy has no destructor: the items still belong to the original.
export fn WMCreateArrayWithArray(array: *const Array) *Array {
    const copy = WMCreateArray(0);
    WMAppendArray(copy, array);
    return copy;
}

export fn WMEmptyArray(array: *Array) void {
    if (array.destructor) |destroy| {
        while (array.list.pop()) |item| destroy(item);
    }
    array.list.clearRetainingCapacity();
}

export fn WMFreeArray(array_or_null: ?*Array) void {
    const array = array_or_null orelse return;
    WMEmptyArray(array);
    array.list.deinit(gpa);
    gpa.destroy(array);
}

export fn WMGetArrayItemCount(array: ?*const Array) c_int {
    return if (array) |a| cast(c_int, a.list.items.len) else 0;
}

export fn WMAppendArray(array_or_null: ?*Array, other_or_null: ?*const Array) void {
    const array = array_or_null orelse return;
    const other = other_or_null orelse return;
    // First of all, because both may be the same array
    array.list.ensureUnusedCapacity(gpa, other.list.items.len) catch memory.oom();
    array.list.appendSliceAssumeCapacity(other.list.items);
}

export fn WMAddToArray(array_or_null: ?*Array, item: Item) void {
    const array = array_or_null orelse return;
    array.list.append(gpa, item) catch memory.oom();
}

export fn WMInsertInArray(array_or_null: ?*Array, index: c_int, item: Item) void {
    const array = array_or_null orelse return;
    array.insert(checked(index, array.list.items.len + 1) orelse return, item);
}

/// Returns the old item. An index just after the last item appends.
export fn WMReplaceInArray(array_or_null: ?*Array, index: c_int, item: Item) Item {
    const array = array_or_null orelse return null;
    const i = checked(index, array.list.items.len + 1) orelse return null;
    if (i == array.list.items.len) {
        array.insert(i, item);
        return null;
    }
    const old = array.list.items[i];
    array.list.items[i] = item;
    return old;
}

export fn WMDeleteFromArray(array_or_null: ?*Array, index: c_int) c_int {
    const array = array_or_null orelse return 0;
    array.delete(checked(index, array.list.items.len) orelse return 0);
    return 1;
}

export fn WMRemoveFromArrayMatching(array_or_null: ?*Array, match: ?*const MatchDataProc, cdata: Item) c_int {
    const array = array_or_null orelse return 1;
    array.delete(array.find(match, cdata) orelse return 0);
    return 1;
}

export fn WMGetFromArray(array_or_null: ?*const Array, index: c_int) Item {
    const array = array_or_null orelse return null;
    return array.list.items[checked(index, array.list.items.len) orelse return null];
}

export fn WMPopFromArray(array_or_null: ?*Array) Item {
    const array = array_or_null orelse return null;
    return array.list.pop() orelse null;
}

export fn WMFindInArray(array_or_null: ?*const Array, match: ?*const MatchDataProc, cdata: Item) c_int {
    const array = array_or_null orelse return not_found;
    return cast(c_int, array.find(match, cdata) orelse return not_found);
}

export fn WMCountInArray(array_or_null: ?*const Array, item: Item) c_int {
    const array = array_or_null orelse return 0;
    var n: c_int = 0;
    for (array.list.items) |other| n += @intFromBool(other == item);
    return n;
}

/// Items that compare equal keep their order.
export fn WMSortArray(array_or_null: ?*Array, compare: *const CompareDataProc) void {
    const array = array_or_null orelse return;
    std.mem.sort(Item, array.list.items, compare, struct {
        fn lessThan(compareItems: *const CompareDataProc, a: Item, b: Item) bool {
            return compareItems(&a, &b) < 0;
        }
    }.lessThan);
}

export fn WMMapArray(array_or_null: ?*Array, function: *const fn (Item, Item) callconv(.c) void, data: Item) void {
    const array = array_or_null orelse return;
    var i: usize = 0;
    while (i < array.list.items.len) : (i += 1) function(array.list.items[i], data);
}

/// Moves the iterator to the index, or to WANotFound if there is no such item.
fn iterate(array_or_null: ?*const Array, iter: *c_int, index: c_int) Item {
    iter.* = not_found;
    const array = array_or_null orelse return null;
    const i = checked(index, array.list.items.len) orelse return null;
    iter.* = index;
    return array.list.items[i];
}

export fn WMArrayFirst(array: ?*const Array, iter: *c_int) Item {
    return iterate(array, iter, 0);
}

export fn WMArrayLast(array: ?*const Array, iter: *c_int) Item {
    return iterate(array, iter, WMGetArrayItemCount(array) - 1);
}

export fn WMArrayNext(array: ?*const Array, iter: *c_int) Item {
    return iterate(array, iter, if (iter.* >= 0) iter.* + 1 else not_found);
}

export fn WMArrayPrevious(array: ?*const Array, iter: *c_int) Item {
    return iterate(array, iter, if (iter.* >= 0) iter.* - 1 else not_found);
}

const testing = std.testing;

fn fake(n: usize) Item {
    return @ptrFromInt(n * 8);
}

fn expectItems(expected: []const usize, array: *const Array) !void {
    try testing.expectEqual(expected.len, array.list.items.len);
    for (expected, array.list.items) |n, item| try testing.expectEqual(fake(n), item);
}

test "add, insert, replace, delete" {
    const array = WMCreateArray(1);
    defer WMFreeArray(array);
    for (1..5) |n| WMAddToArray(array, fake(n));
    WMInsertInArray(array, 0, fake(9));
    WMInsertInArray(array, 5, fake(8));
    WMInsertInArray(array, 7, fake(7)); // ignored: beyond the end
    WMInsertInArray(array, -1, fake(7));
    try expectItems(&.{ 9, 1, 2, 3, 4, 8 }, array);

    try testing.expectEqual(fake(1), WMReplaceInArray(array, 1, fake(6)));
    try testing.expectEqual(null, WMReplaceInArray(array, 6, fake(5)));
    try testing.expectEqual(1, WMDeleteFromArray(array, 0));
    try testing.expectEqual(0, WMDeleteFromArray(array, 6));
    try testing.expectEqual(1, WMRemoveFromArrayMatching(array, null, fake(3)));
    try testing.expectEqual(0, WMRemoveFromArrayMatching(array, null, fake(3)));
    try expectItems(&.{ 6, 2, 4, 8, 5 }, array);

    try testing.expectEqual(fake(5), WMPopFromArray(array));
    try testing.expectEqual(2, WMFindInArray(array, null, fake(4)));
    try testing.expectEqual(not_found, WMFindInArray(array, null, fake(5)));
}

test "append an array to itself" {
    const array = WMCreateArray(0);
    defer WMFreeArray(array);
    for (1..4) |n| WMAddToArray(array, fake(n));
    WMAppendArray(array, array);
    try expectItems(&.{ 1, 2, 3, 1, 2, 3 }, array);
    try testing.expectEqual(2, WMCountInArray(array, fake(2)));
}

test "the destructor is called for deleted items, but not by copies" {
    const Log = struct {
        var sum: usize = 0;
        fn destroy(item: Item) callconv(.c) void {
            sum = sum * 10 + @intFromPtr(item) / 8;
        }
    };
    const array = WMCreateArrayWithDestructor(0, Log.destroy);
    for (1..5) |n| WMAddToArray(array, fake(n));
    WMFreeArray(WMCreateArrayWithArray(array));
    _ = WMPopFromArray(array);
    try testing.expectEqual(0, Log.sum);
    _ = WMDeleteFromArray(array, 0);
    WMFreeArray(array);
    try testing.expectEqual(132, Log.sum);
}

test "iterate, also over null items and no array" {
    const array = WMCreateArray(0);
    defer WMFreeArray(array);
    for ([_]Item{ fake(1), null, fake(2) }) |item| WMAddToArray(array, item);
    var i: c_int = undefined;
    var n: usize = 0;
    var item = WMArrayFirst(array, &i);
    while (i != not_found) : (item = WMArrayNext(array, &i)) {
        try testing.expectEqual(array.list.items[n], item);
        n += 1;
    }
    try testing.expectEqual(3, n);
    try testing.expectEqual(null, WMArrayNext(array, &i)); // stays at the end
    try testing.expectEqual(not_found, i);
    item = WMArrayLast(array, &i);
    while (i != not_found) : (item = WMArrayPrevious(array, &i)) {
        n -= 1;
        try testing.expectEqual(array.list.items[n], item);
    }
    try testing.expectEqual(0, n);
    _ = WMArrayFirst(null, &i);
    try testing.expectEqual(not_found, i);
}

test "sorting is stable" {
    const compareTens = struct {
        fn compare(a: *const Item, b: *const Item) callconv(.c) c_int {
            return cast(c_int, @intFromPtr(a.*) / 80) - cast(c_int, @intFromPtr(b.*) / 80);
        }
    }.compare;
    const array = WMCreateArray(0);
    defer WMFreeArray(array);
    for ([_]usize{ 32, 11, 35, 12, 21, 10 }) |n| WMAddToArray(array, fake(n));
    WMSortArray(array, compareTens);
    try expectItems(&.{ 11, 12, 10, 21, 32, 35 }, array);
}
