//! Which sizes a program allows for its window. Knows nothing about windows.

const std = @import("std");

/// Programs can ask for a ratio of 1 to 2 billion, so the numbers get large on the way.
pub const Size = struct { w: i128, h: i128 };

pub const Limits = struct {
    min: Size = .{ .w = 1, .h = 1 },
    max: Size,
    /// The size changes in steps of this.
    step: Size = .{ .w = 1, .h = 1 },
    /// Where the steps begin, or 0 for the smallest size.
    base: Size = .{ .w = 0, .h = 0 },
    /// Of the width and the height.
    ratio: ?Ratio = null,
    /// Instead of a size where both sides are too large.
    fallback: Size,
};

pub const Ratio = struct { min: Size, max: Size };

/// The nearest size that is allowed. It can be negative if the limits contradict each other.
pub fn constrain(wanted: Size, limits: Limits) Size {
    const min = limits.min;
    const max = limits.max;
    var size: Size = .{ .w = @max(wanted.w, min.w), .h = @max(wanted.h, min.h) };

    if (size.w > max.w and size.h < max.h) {
        size.w = @divTrunc(size.h * 4, 3);
    } else if (size.h > max.h and size.w < max.w) {
        size.h = @divTrunc(size.w * 3, 4);
    } else if (size.w > max.w and size.h > max.h) {
        size = limits.fallback;
    }
    if (limits.ratio) |ratio| size = withRatio(size, ratio, min, max);
    return .{
        .w = inSteps(size.w, if (limits.base.w != 0) limits.base.w else min.w, limits.step.w),
        .h = inSteps(size.h, if (limits.base.h != 0) limits.base.h else min.h, limits.step.h),
    };
}

fn inSteps(size: i128, start: i128, step: i128) i128 {
    return @divTrunc(size - start, step) * step + start;
}

/// A ratio of 1 to 1 does not count.
fn withRatio(wanted: Size, ratio: Ratio, min: Size, max: Size) Size {
    var size = wanted;
    const most = ratio.max;
    if (!isOne(most) and size.w * most.h > size.h * most.w) {
        if (most.w > most.h) {
            size.h = heightFor(size.w, most);
            if (size.h > max.h) size = .{ .w = widthFor(max.h, most), .h = max.h };
        } else {
            size.w = widthFor(size.h, most);
            if (size.w > max.w) size = .{ .w = max.w, .h = heightFor(max.w, most) };
        }
    }
    const least = ratio.min;
    if (!isOne(least) and size.w * least.h < size.h * least.w) {
        if (least.w > least.h) {
            size.h = heightFor(size.w, least);
            if (size.h < min.h) size = .{ .w = widthFor(min.h, least), .h = min.h };
        } else {
            size.w = widthFor(size.h, least);
            if (size.w < min.w) size = .{ .w = min.w, .h = heightFor(min.w, least) };
        }
    }
    return size;
}

fn isOne(ratio: Size) bool {
    return ratio.w == 1 and ratio.h == 1;
}

fn heightFor(width: i128, ratio: Size) i128 {
    return @divTrunc(width * ratio.h, ratio.w);
}

fn widthFor(height: i128, ratio: Size) i128 {
    return @divTrunc(height * ratio.w, ratio.h);
}

/// The largest length up to `most` that is some steps longer than `base`.
pub fn crop(length: c_uint, most: c_uint, base: c_uint, step: c_uint) c_uint {
    return if (length > most) most -% (most -% base) % step else length;
}

const expectEqual = std.testing.expectEqual;
const screen: Limits = .{ .max = .{ .w = 2000, .h = 1600 }, .fallback = .{ .w = 872, .h = 672 } };

test "between the smallest and the largest size" {
    var limits = screen;
    limits.min = .{ .w = 50, .h = 40 };
    try expectEqual(Size{ .w = 50, .h = 300 }, constrain(.{ .w = 3, .h = 300 }, limits));
    try expectEqual(Size{ .w = 400, .h = 300 }, constrain(.{ .w = 2001, .h = 300 }, limits));
    try expectEqual(Size{ .w = 300, .h = 225 }, constrain(.{ .w = 300, .h = 1601 }, limits));
    try expectEqual(Size{ .w = 872, .h = 672 }, constrain(.{ .w = 3000, .h = 3000 }, limits));
}

test "in steps" {
    var limits = screen;
    limits.step = .{ .w = 7, .h = 13 };
    limits.min = .{ .w = 39, .h = 44 };
    try expectEqual(Size{ .w = 39 + 7, .h = 44 }, constrain(.{ .w = 50, .h = 56 }, limits));
    limits.base = .{ .w = 4, .h = 5 };
    try expectEqual(Size{ .w = 46, .h = 44 }, constrain(.{ .w = 50, .h = 56 }, limits));
}

test "with a ratio" {
    var limits = screen;
    limits.ratio = .{ .min = .{ .w = 2, .h = 1 }, .max = .{ .w = 2, .h = 1 } };
    try expectEqual(Size{ .w = 220, .h = 110 }, constrain(.{ .w = 220, .h = 100 }, limits));
    try expectEqual(Size{ .w = 200, .h = 100 }, constrain(.{ .w = 200, .h = 120 }, limits));
    limits.ratio = .{ .min = .{ .w = 1, .h = 1 }, .max = .{ .w = 1, .h = 1 } };
    try expectEqual(Size{ .w = 200, .h = 120 }, constrain(.{ .w = 200, .h = 120 }, limits));
}

test crop {
    try expectEqual(90, crop(90, 100, 0, 7));
    try expectEqual(98, crop(120, 100, 0, 7));
    try expectEqual(95, crop(120, 100, 4, 7));
}
