//! What becomes of a window that is maximized in some directions when the user asks for
//! others. Knows nothing about windows.

const std = @import("std");
const heads = @import("heads.zig");

/// Those in which a window is maximized. Saved states have them as a number, so the order must
/// stay.
pub const Directions = packed struct(u8) {
    horizontal: bool = false,
    vertical: bool = false,
    left: bool = false,
    right: bool = false,
    top: bool = false,
    bottom: bool = false,
    /// As large as possible without covering other windows.
    maximus: bool = false,
    central: bool = false,

    pub const none: Directions = .{};
    /// The whole monitor.
    pub const both: Directions = .{ .horizontal = true, .vertical = true };

    /// What does not fit was never a direction.
    pub fn fromNumber(number: c_int) Directions {
        return @bitCast(@as(u8, @truncate(@as(c_uint, @bitCast(number)))));
    }

    pub fn toNumber(directions: Directions) u8 {
        return @bitCast(directions);
    }

    /// Whether there is one at all.
    pub fn any(directions: Directions) bool {
        return directions.toNumber() != 0;
    }

    pub fn is(directions: Directions, others: Directions) bool {
        return directions == others;
    }

    pub fn hasAny(directions: Directions, these: Directions) bool {
        return directions.toNumber() & these.toNumber() != 0;
    }

    pub fn hasAll(directions: Directions, these: Directions) bool {
        return directions.toNumber() & these.toNumber() == these.toNumber();
    }

    pub fn with(directions: Directions, these: Directions) Directions {
        return @bitCast(directions.toNumber() | these.toNumber());
    }

    pub fn without(directions: Directions, these: Directions) Directions {
        return @bitCast(directions.toNumber() & ~these.toNumber());
    }

    /// Those that are in both of them.
    pub fn only(directions: Directions, these: Directions) Directions {
        return @bitCast(directions.toNumber() & these.toNumber());
    }

    /// Those that are only in one of them.
    pub fn difference(directions: Directions, others: Directions) Directions {
        return @bitCast(directions.toNumber() ^ others.toNumber());
    }
};

pub const Change = union(enum) {
    unmaximize,
    /// In these directions.
    maximize: Directions,
    /// The same, and it stays on its monitor even if the mouse is on another one.
    maximize_here: Directions,
};

/// From one of them to the other.
fn between(current: Directions, requested: Directions, one: Directions, other: Directions) bool {
    return (requested.hasAll(one) and current.hasAll(other)) or (requested.hasAll(other) and current.hasAll(one));
}

/// They must be different ones. With `alternate` two halves next to each other become a whole
/// one, and two quarters a half.
pub fn change(current: Directions, requested: Directions, alternate: bool) Change {
    const difference = current.difference(requested);
    // One half is still needed for the other direction
    if (difference.is(.{ .left = true }) or difference.is(.{ .right = true }) or
        difference.is(.{ .top = true }) or difference.is(.{ .bottom = true })) return .unmaximize;

    if (alternate) {
        const top_left: Directions = .{ .left = true, .top = true };
        const top_right: Directions = .{ .right = true, .top = true };
        const bottom_left: Directions = .{ .left = true, .bottom = true };
        const bottom_right: Directions = .{ .right = true, .bottom = true };
        if (between(current, requested, top_left, top_right)) return .{ .maximize_here = .{ .top = true, .horizontal = true } };
        if (between(current, requested, bottom_left, bottom_right)) return .{ .maximize_here = .{ .bottom = true, .horizontal = true } };
        if (between(current, requested, bottom_left, top_left)) return .{ .maximize_here = .{ .left = true, .vertical = true } };
        if (between(current, requested, bottom_right, top_right)) return .{ .maximize_here = .{ .right = true, .vertical = true } };
        if (between(current, requested, .{ .left = true, .vertical = true }, .{ .right = true, .vertical = true }) or
            between(current, requested, .{ .top = true, .horizontal = true }, .{ .bottom = true, .horizontal = true }))
            return .{ .maximize_here = .both };
    }
    if (requested.is(.both) or requested.is(.{ .maximus = true })) return .{ .maximize = requested };

    var result = difference;
    if (requested.central) {
        result.central = true;
        // What it was before does not matter
        if (current.hasAny(.both)) {
            result = result.without(.both);
        } else for ([_]Directions{
            .{ .top = true, .left = true },
            .{ .top = true, .right = true },
            .{ .bottom = true, .left = true },
            .{ .bottom = true, .right = true },
        }) |corner| {
            if (!current.hasAll(corner)) continue;
            result = result.without(corner);
            break;
        }
    } else if (requested.left or requested.right) {
        result.left = requested.left;
        result.right = !requested.left;
        result.horizontal = false;
        besides(&result, requested, .{ .top = true, .bottom = true }, .{ .vertical = true });
    }
    if (requested.top or requested.bottom) {
        result.top = requested.top;
        result.bottom = !requested.top;
        result.vertical = false;
        besides(&result, requested, .{ .left = true, .right = true }, .{ .horizontal = true });
    }
    if (requested.horizontal) result = result.without(.{ .left = true, .right = true });
    if (requested.vertical) result = result.without(.{ .top = true, .bottom = true });
    result.maximus = false;
    return .{ .maximize = result };
}

/// A half has the full length in the other direction, unless it is a quarter.
fn besides(result: *Directions, requested: Directions, across: Directions, full: Directions) void {
    const quarter = requested.only(across);
    result.* = result.with(if (quarter.any()) quarter else full);
}

/// Where a half goes when it is requested again: to the next monitor, on the other side.
pub fn beyond(current: Directions) ?struct { direction: heads.Direction, becomes: Directions } {
    // For quarters it is not clear
    if (!current.hasAny(.both)) return null;
    if (current.left) return .{ .direction = .left, .becomes = .{ .right = true, .vertical = true } };
    if (current.right) return .{ .direction = .right, .becomes = .{ .left = true, .vertical = true } };
    if (current.top) return .{ .direction = .up, .becomes = .{ .bottom = true, .horizontal = true } };
    if (current.bottom) return .{ .direction = .down, .becomes = .{ .top = true, .horizontal = true } };
    return null;
}

const expectEqual = std.testing.expectEqual;

test "from nothing" {
    for ([_]Directions{
        .{ .left = true, .vertical = true },
        .{ .top = true, .left = true },
        .{ .maximus = true },
        .{ .central = true },
        .{ .horizontal = true },
    }) |wanted| try expectEqual(Change{ .maximize = wanted }, change(.none, wanted, false));
}

test "from one to another" {
    const left: Directions = .{ .left = true, .vertical = true };
    const right: Directions = .{ .right = true, .vertical = true };
    const top_left: Directions = .{ .left = true, .top = true };
    const top_right: Directions = .{ .right = true, .top = true };
    try expectEqual(Change{ .maximize = .both }, change(.{ .horizontal = true }, .{ .vertical = true }, false));
    try expectEqual(Change{ .maximize = right }, change(left, right, false));
    try expectEqual(Change{ .maximize_here = .both }, change(left, right, true));
    try expectEqual(Change{ .maximize = top_right }, change(top_left, top_right, false));
    try expectEqual(Change{ .maximize_here = .{ .top = true, .horizontal = true } }, change(top_left, top_right, true));
    try expectEqual(Change{ .maximize_here = left }, change(top_left, .{ .left = true, .bottom = true }, true));
    try expectEqual(Change{ .maximize = .{ .central = true } }, change(.both, .{ .central = true }, false));
    try expectEqual(Change.unmaximize, change(left, .{ .vertical = true }, false));
}

test "to the next monitor" {
    try expectEqual(null, beyond(.{ .left = true, .top = true }));
    try expectEqual(null, beyond(.both));
    try expectEqual(Directions{ .right = true, .vertical = true }, beyond(.{ .left = true, .vertical = true }).?.becomes);
    try expectEqual(Directions{ .top = true, .horizontal = true }, beyond(.{ .bottom = true, .horizontal = true }).?.becomes);
}

test "the numbers of saved states" {
    try expectEqual(0x01, (Directions{ .horizontal = true }).toNumber());
    try expectEqual(0x06, (Directions{ .left = true, .vertical = true }).toNumber());
    try expectEqual(0x14, (Directions{ .left = true, .top = true }).toNumber());
    try expectEqual(0x80, (Directions{ .central = true }).toNumber());
    try expectEqual(Directions.both, Directions.fromNumber(0x103));
}
