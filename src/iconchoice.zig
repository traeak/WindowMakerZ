//! Programs offer their icon in several sizes. This finds the best one, without X.

const std = @import("std");

/// Each pixel is 0xAARRGGBB.
pub const Icon = struct { width: c_int, height: c_int, pixels: []const c_long };

/// The property has the width, the height and the pixels of each of them.
const Iterator = struct {
    rest: []const c_long,

    /// Ends at the first one that cannot be right.
    fn next(it: *Iterator) ?Icon {
        if (it.rest.len < 2) return null;
        const width: c_int = @truncate(it.rest[0]);
        const height: c_int = @truncate(it.rest[1]);
        if (width < 1 or height < 1 or width > 4096 or height > 4096) return null;
        const size: usize = @intCast(width * height);
        if (size > it.rest.len - 2) return null;
        defer it.rest = it.rest[2 + size ..];
        return .{ .width = width, .height = height, .pixels = it.rest[2..][0..size] };
    }
};

/// The one that is closest to the wanted size without being larger. If all are larger, the largest,
/// as that looks best when it is made smaller.
pub fn best(numbers: []const c_long, wanted: c_int) ?Icon {
    var found: ?Icon = null;
    var least: i64 = 2 * @as(i64, wanted) * wanted;
    var icons: Iterator = .{ .rest = numbers };
    while (icons.next()) |icon| {
        if (icon.width > wanted or icon.height > wanted) continue;
        const dx: i64 = wanted - icon.width;
        const dy: i64 = wanted - icon.height;
        const difference = dx * dx + dy * dy;
        if (difference < least) {
            found = icon;
            least = difference;
        }
    }
    if (found != null) return found;

    var largest: usize = 0;
    icons = .{ .rest = numbers };
    while (icons.next()) |icon| if (icon.pixels.len > largest) {
        found = icon;
        largest = icon.pixels.len;
    };
    return found;
}

fn sizeOfBest(sizes: []const [2]c_int, wanted: c_int) !?[2]c_int {
    const allocator = std.testing.allocator;
    var numbers: std.ArrayList(c_long) = .empty;
    defer numbers.deinit(allocator);
    for (sizes) |size| {
        try numbers.appendSlice(allocator, &.{ size[0], size[1] });
        try numbers.appendNTimes(allocator, 0, @intCast(size[0] * size[1]));
    }
    const icon = best(numbers.items, wanted) orelse return null;
    try std.testing.expectEqual(@as(usize, @intCast(icon.width * icon.height)), icon.pixels.len);
    return .{ icon.width, icon.height };
}

test "the closest one that fits" {
    const sizes = [_][2]c_int{ .{ 16, 16 }, .{ 48, 48 }, .{ 32, 32 }, .{ 128, 128 } };
    try std.testing.expectEqual([2]c_int{ 48, 48 }, (try sizeOfBest(&sizes, 64)).?);
    try std.testing.expectEqual([2]c_int{ 48, 48 }, (try sizeOfBest(&sizes, 48)).?);
    try std.testing.expectEqual([2]c_int{ 32, 32 }, (try sizeOfBest(&sizes, 47)).?);
    // Both sides have to fit
    try std.testing.expectEqual([2]c_int{ 16, 16 }, (try sizeOfBest(&.{ .{ 20, 70 }, .{ 16, 16 } }, 64)).?);
}

test "the largest one if none fits" {
    try std.testing.expectEqual([2]c_int{ 96, 96 }, (try sizeOfBest(&.{ .{ 70, 70 }, .{ 96, 96 }, .{ 80, 80 } }, 64)).?);
    // The first of two
    try std.testing.expectEqual([2]c_int{ 70, 90 }, (try sizeOfBest(&.{ .{ 70, 90 }, .{ 90, 70 } }, 64)).?);
}

test "wrong data" {
    try std.testing.expectEqual(null, best(&.{}, 64));
    try std.testing.expectEqual(null, best(&.{1}, 64));
    try std.testing.expectEqual(null, best(&.{ 2, 2, 0, 0, 0 }, 64));
    try std.testing.expectEqual(null, best(&.{ 0, 1, 0 }, 64));
    try std.testing.expectEqual(null, best(&.{ -1, -1, 0 }, 64));
    try std.testing.expectEqual(null, best(&.{ 4097, 1 }, 64));
    // Those before it still count
    try std.testing.expectEqual(5, best(&.{ 1, 1, 5, 9, 9, 0 }, 64).?.pixels[0]);
}
