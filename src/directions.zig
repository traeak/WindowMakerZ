//! What becomes of a window that is maximized in some directions when the user asks for
//! others. Knows nothing about windows.

const std = @import("std");
const heads = @import("heads.zig");

pub const horizontal: c_int = 1 << 0;
pub const vertical: c_int = 1 << 1;
pub const left: c_int = 1 << 2;
pub const right: c_int = 1 << 3;
pub const top: c_int = 1 << 4;
pub const bottom: c_int = 1 << 5;
pub const maximus: c_int = 1 << 6;
pub const central: c_int = 1 << 7;
/// How the user asked for it: these do not stand for a direction.
pub const ignore_monitors: c_int = 1 << 8;
pub const keyboard: c_int = 1 << 9;
pub const all = horizontal | vertical | left | right | top | bottom | maximus | central;

pub const Change = union(enum) {
    unmaximize,
    /// In these directions.
    maximize: c_int,
    /// The same, and it stays on its monitor even if the mouse is on another one.
    maximize_here: c_int,
};

/// Whether all of these are among them.
fn has(directions: c_int, these: c_int) bool {
    return directions & these == these;
}

/// From one of them to the other.
fn between(current: c_int, requested: c_int, one: c_int, other: c_int) bool {
    return (has(requested, one) and has(current, other)) or (has(requested, other) and has(current, one));
}

/// They must be different ones. With `alternate` two halves next to each other become a whole
/// one, and two quarters a half.
pub fn change(current: c_int, requested: c_int, alternate: bool) Change {
    const difference = current ^ requested;
    // One half is still needed for the other direction
    if (difference == left or difference == right or difference == top or difference == bottom) return .unmaximize;

    if (alternate) {
        if (between(current, requested, left | top, right | top)) return .{ .maximize_here = top | horizontal };
        if (between(current, requested, left | bottom, right | bottom)) return .{ .maximize_here = bottom | horizontal };
        if (between(current, requested, left | bottom, left | top)) return .{ .maximize_here = left | vertical };
        if (between(current, requested, right | bottom, right | top)) return .{ .maximize_here = right | vertical };
        if (between(current, requested, left | vertical, right | vertical) or
            between(current, requested, top | horizontal, bottom | horizontal))
            return .{ .maximize_here = horizontal | vertical };
    }
    if (requested == horizontal | vertical or requested == maximus) return .{ .maximize = requested };

    var result = difference;
    if (requested & central != 0) {
        result |= central;
        // What it was before does not matter
        if (current & (horizontal | vertical) != 0) {
            result &= ~(horizontal | vertical);
        } else for ([_]c_int{ top | left, top | right, bottom | left, bottom | right }) |corner| {
            if (!has(current, corner)) continue;
            result &= ~corner;
            break;
        }
    } else if (requested & left != 0) {
        result = half(result, requested, left, right, top | bottom, vertical, horizontal);
    } else if (requested & right != 0) {
        result = half(result, requested, right, left, top | bottom, vertical, horizontal);
    }
    if (requested & top != 0) {
        result = half(result, requested, top, bottom, left | right, horizontal, vertical);
    } else if (requested & bottom != 0) {
        result = half(result, requested, bottom, top, left | right, horizontal, vertical);
    }
    if (requested & horizontal != 0) result &= ~(left | right);
    if (requested & vertical != 0) result &= ~(top | bottom);
    return .{ .maximize = result & ~maximus };
}

/// A half has the full length in the other direction, unless it is a quarter.
fn half(before: c_int, requested: c_int, this: c_int, opposite: c_int, across: c_int, full: c_int, along: c_int) c_int {
    const quarter = requested & across;
    return (before | this | if (quarter == 0) full else quarter) & ~(along | opposite);
}

/// Where a half goes when it is requested again: to the next monitor, on the other side.
pub fn beyond(current: c_int) ?struct { direction: heads.Direction, becomes: c_int } {
    // For quarters it is not clear
    if (current & (vertical | horizontal) == 0) return null;
    if (current & left != 0) return .{ .direction = .left, .becomes = right | vertical };
    if (current & right != 0) return .{ .direction = .right, .becomes = left | vertical };
    if (current & top != 0) return .{ .direction = .up, .becomes = bottom | horizontal };
    if (current & bottom != 0) return .{ .direction = .down, .becomes = top | horizontal };
    return null;
}

const expectEqual = std.testing.expectEqual;

test "from nothing" {
    try expectEqual(Change{ .maximize = left | vertical }, change(0, left | vertical, false));
    try expectEqual(Change{ .maximize = top | left }, change(0, top | left, false));
    try expectEqual(Change{ .maximize = maximus }, change(0, maximus, false));
    try expectEqual(Change{ .maximize = central }, change(0, central, false));
    try expectEqual(Change{ .maximize = horizontal }, change(0, horizontal, false));
}

test "from one to another" {
    try expectEqual(Change{ .maximize = horizontal | vertical }, change(horizontal, vertical, false));
    try expectEqual(Change{ .maximize = right | vertical }, change(left | vertical, right | vertical, false));
    try expectEqual(Change{ .maximize_here = horizontal | vertical }, change(left | vertical, right | vertical, true));
    try expectEqual(Change{ .maximize = right | top }, change(left | top, right | top, false));
    try expectEqual(Change{ .maximize_here = top | horizontal }, change(left | top, right | top, true));
    try expectEqual(Change{ .maximize_here = left | vertical }, change(left | top, left | bottom, true));
    try expectEqual(Change{ .maximize = central }, change(horizontal | vertical, central, false));
    try expectEqual(Change.unmaximize, change(left | vertical, vertical, false));
}

test "to the next monitor" {
    try expectEqual(null, beyond(left | top));
    try expectEqual(null, beyond(horizontal | vertical));
    try expectEqual(right | vertical, beyond(left | vertical).?.becomes);
    try expectEqual(top | horizontal, beyond(bottom | horizontal).?.becomes);
}
