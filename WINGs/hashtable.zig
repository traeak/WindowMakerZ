//! WMHashTable: the C interface to an ArrayHashMap of pointers.
//!
//! It is enumerated in the order of insertion. Property lists are written that
//! way, so configuration files keep their order.

const std = @import("std");
const cast = @import("cast").cast;
const memory = @import("memory.zig");
const gpa = memory.gpa;

const Pointer = ?*const anyopaque;

/// WMHashTableCallbacks
const Callbacks = extern struct {
    /// Null hashes the pointer itself
    hash: ?*const fn (Pointer) callconv(.c) c_uint = null,
    /// Null compares the pointers
    keyIsEqual: ?*const fn (Pointer, Pointer) callconv(.c) c_int = null,
};

const Context = struct {
    callbacks: Callbacks,

    pub fn hash(context: Context, key: Pointer) u32 {
        const hashKey = context.callbacks.hash orelse return @truncate(std.hash.int(@intFromPtr(key)));
        return hashKey(key);
    }

    pub fn eql(context: Context, key: Pointer, other: Pointer, _: usize) bool {
        const isEqual = context.callbacks.keyIsEqual orelse return key == other;
        return isEqual(key, other) != 0;
    }
};

/// Stores the hashes, because C code may free the keys before the table.
const Map = std.array_hash_map.Custom(Pointer, Pointer, Context, true);

const HashTable = struct {
    map: Map,
    context: Context,
};

/// WMHashEnumerator, which C code keeps on its stack.
const Enumerator = extern struct {
    table: *const HashTable,
    index: c_int,

    fn next(e: *Enumerator) ?usize {
        const i = cast(usize, e.index);
        if (i >= e.table.map.count()) return null;
        e.index += 1;
        return i;
    }
};

export fn WMCreateHashTable(callbacks: Callbacks) *HashTable {
    const table = gpa.create(HashTable) catch memory.oom();
    table.* = .{ .map = .empty, .context = .{ .callbacks = callbacks } };
    return table;
}

export fn WMFreeHashTable(table: *HashTable) void {
    table.map.deinit(gpa);
    gpa.destroy(table);
}

export fn WMCountHashTable(table: *const HashTable) c_uint {
    return cast(c_uint, table.map.count());
}

export fn WMHashGet(table: *const HashTable, key: Pointer) ?*anyopaque {
    return @constCast(table.map.getContext(key, table.context) orelse null);
}

export fn WMHashGetItemAndKey(table: *const HashTable, key: Pointer, item: ?*Pointer, stored_key: ?*Pointer) c_int {
    return entryAt(table, table.map.getIndexContext(key, table.context), item, stored_key);
}

/// Returns the old data if the key is in the table already. The new key
/// replaces the old one also in this case.
export fn WMHashInsert(table: *HashTable, key: Pointer, data: Pointer) ?*anyopaque {
    const entry = table.map.getOrPutContext(gpa, key, table.context) catch memory.oom();
    const old = if (entry.found_existing) entry.value_ptr.* else null;
    entry.key_ptr.* = key;
    entry.value_ptr.* = data;
    return @constCast(old);
}

export fn WMHashRemove(table: *HashTable, key: Pointer) void {
    _ = table.map.orderedRemoveContext(key, table.context);
}

export fn WMEnumerateHashTable(table: *const HashTable) Enumerator {
    return .{ .table = table, .index = 0 };
}

export fn WMNextHashEnumeratorItem(e: *Enumerator) ?*anyopaque {
    return @constCast(e.table.map.values()[e.next() orelse return null]);
}

export fn WMNextHashEnumeratorKey(e: *Enumerator) ?*anyopaque {
    return @constCast(e.table.map.keys()[e.next() orelse return null]);
}

export fn WMNextHashEnumeratorItemAndKey(e: *Enumerator, item: ?*Pointer, key: ?*Pointer) c_int {
    return entryAt(e.table, e.next(), item, key);
}

fn entryAt(table: *const HashTable, index: ?usize, item: ?*Pointer, key: ?*Pointer) c_int {
    const i = index orelse return 0;
    if (item) |ret| ret.* = table.map.values()[i];
    if (key) |ret| ret.* = table.map.keys()[i];
    return 1;
}

fn string(key: Pointer) [:0]const u8 {
    return std.mem.span(@as([*:0]const u8, @ptrCast(key.?)));
}

fn hashString(key: Pointer) callconv(.c) c_uint {
    return std.array_hash_map.hashString(string(key));
}

fn stringsAreEqual(a: Pointer, b: Pointer) callconv(.c) c_int {
    return @intFromBool(std.mem.eql(u8, string(a), string(b)));
}

export const WMIntHashCallbacks: Callbacks = .{};

/// The strings are not copied.
export const WMStringPointerHashCallbacks: Callbacks = .{
    .hash = hashString,
    .keyIsEqual = stringsAreEqual,
};

const testing = std.testing;

test "strings are compared by content" {
    const table = WMCreateHashTable(WMStringPointerHashCallbacks);
    defer WMFreeHashTable(table);
    const key = "key".*;
    const same = "key".*;
    try testing.expectEqual(null, WMHashInsert(table, &key, "old"));
    try testing.expectEqualStrings("old", string(WMHashInsert(table, &same, "new")));
    try testing.expectEqual(1, WMCountHashTable(table));

    var item: Pointer = null;
    var stored: Pointer = null;
    try testing.expectEqual(1, WMHashGetItemAndKey(table, "key", &item, &stored));
    try testing.expectEqualStrings("new", string(item));
    try testing.expectEqual(@as(Pointer, &same), stored);
    try testing.expectEqual(0, WMHashGetItemAndKey(table, "other", &item, &stored));
}

test "enumeration keeps the order of insertion" {
    const table = WMCreateHashTable(WMIntHashCallbacks);
    defer WMFreeHashTable(table);
    var numbers: [100]usize = undefined;
    for (&numbers, 0..) |*n, i| {
        n.* = i;
        _ = WMHashInsert(table, n, n);
    }
    for (0..50) |i| WMHashRemove(table, &numbers[i * 2]);
    WMHashRemove(table, &numbers[0]); // not there any more

    var e = WMEnumerateHashTable(table);
    var i: usize = 1;
    while (WMNextHashEnumeratorItem(&e)) |item| : (i += 2) {
        try testing.expectEqual(@as(?*anyopaque, &numbers[i]), item);
        try testing.expectEqual(@as(?*anyopaque, &numbers[i]), WMHashGet(table, item));
    }
    try testing.expectEqual(101, i);
    try testing.expectEqual(null, WMHashGet(table, &numbers[0]));
}
