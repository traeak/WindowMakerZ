//! Places on the screen.

/// Also a distance, or a place that counts from the right and the bottom if it is negative.
pub const Point = struct {
    x: c_int = 0,
    y: c_int = 0,
};

pub const Size = struct {
    width: c_uint = 0,
    height: c_uint = 0,
};

pub const Rect = struct {
    pos: Point = .{},
    size: Size = .{},
};

/// The same as a rectangle, by its edges. The second ones are not in it anymore.
pub const Area = struct {
    x1: c_int = 0,
    y1: c_int = 0,
    x2: c_int = 0,
    y2: c_int = 0,
};
