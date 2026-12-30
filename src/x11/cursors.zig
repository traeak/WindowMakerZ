//! The shapes of the pointer. Everybody else says which one of them (see `shapes`) should
//! be shown, and the configuration says what it looks like.

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const screens = @import("../screen.zig");
const c = common.c;

/// One of `shapes`.
pub const Shape = c_uint;

pub const shapes = struct {
    pub const normal: c_int = 0;
    pub const move: c_int = 1;
    pub const resize: c_int = 2;
    pub const resize_top_left: c_int = 3;
    pub const resize_top_right: c_int = 4;
    pub const resize_bottom_left: c_int = 5;
    pub const resize_bottom_right: c_int = 6;
    pub const resize_vertically: c_int = 7;
    pub const resize_horizontally: c_int = 8;
    pub const wait: c_int = 9;
    pub const arrow: c_int = 10;
    pub const question: c_int = 11;
    pub const text: c_int = 12;
    pub const select: c_int = 13;
    pub const capture: c_int = 14;
    pub const root: c_int = 15;
    pub const empty: c_int = 16;
    pub const count: c_int = 17;
};

/// None shows the one of the window behind.
var cursors: [shapes.count]c.Cursor = @splat(c.None);

/// The ones of X that the configuration can name.
const names = .{
    "X_cursor",           "arrow",               "based_arrow_down", "based_arrow_up", "boat",              "bogosity",
    "bottom_left_corner", "bottom_right_corner", "bottom_side",      "bottom_tee",     "box_spiral",        "center_ptr",
    "circle",             "clock",               "coffee_mug",       "cross",          "cross_reverse",     "crosshair",
    "diamond_cross",      "dot",                 "dotbox",           "double_arrow",   "draft_large",       "draft_small",
    "draped_box",         "exchange",            "fleur",            "gobbler",        "gumby",             "hand1",
    "hand2",              "heart",               "icon",             "iron_cross",     "left_ptr",          "left_side",
    "left_tee",           "leftbutton",          "ll_angle",         "lr_angle",       "man",               "middlebutton",
    "mouse",              "pencil",              "pirate",           "plus",           "question_arrow",    "right_ptr",
    "right_side",         "right_tee",           "rightbutton",      "rtl_logo",       "sailboat",          "sb_down_arrow",
    "sb_h_double_arrow",  "sb_left_arrow",       "sb_right_arrow",   "sb_up_arrow",    "sb_v_double_arrow", "shuttle",
    "sizing",             "spider",              "spraycan",         "star",           "target",            "tcross",
    "top_left_arrow",     "top_left_corner",     "top_right_corner", "top_side",       "top_tee",           "trek",
    "ul_angle",           "umbrella",            "ur_angle",         "watch",          "xterm",
};

const glyphs = blk: {
    @setEvalBranchQuota(100_000);
    var result: [names.len]struct { name: []const u8, glyph: c_uint } = undefined;
    for (&result, names) |*entry, name| entry.* = .{ .name = name, .glyph = @field(c, "XC_" ++ name) };
    break :blk result;
};

/// Before the configuration is read.
pub fn wInitCursors() void {
    const first = .{
        .{ shapes.root, c.XC_left_ptr },
        .{ shapes.arrow, c.XC_top_left_arrow },
        .{ shapes.move, c.XC_fleur },
        .{ shapes.resize, c.XC_sizing },
        .{ shapes.resize_top_left, c.XC_top_left_corner },
        .{ shapes.resize_top_right, c.XC_top_right_corner },
        .{ shapes.resize_bottom_left, c.XC_bottom_left_corner },
        .{ shapes.resize_bottom_right, c.XC_bottom_right_corner },
        .{ shapes.resize_vertically, c.XC_sb_v_double_arrow },
        .{ shapes.resize_horizontally, c.XC_sb_h_double_arrow },
        .{ shapes.wait, c.XC_watch },
        .{ shapes.question, c.XC_question_arrow },
        .{ shapes.text, c.XC_xterm },
        .{ shapes.select, c.XC_cross },
        .{ shapes.capture, c.XC_crosshair },
    };
    inline for (first) |entry| cursors[entry[0]] = c.XCreateFontCursor(display.dpy, entry[1]);
    cursors[shapes.empty] = createEmpty();
}

fn createEmpty() c.Cursor {
    const nothing: [1]u8 = .{0};
    const bitmap = c.XCreateBitmapFromData(display.dpy, c.XDefaultRootWindow(display.dpy), &nothing, 1, 1);
    defer _ = c.XFreePixmap(display.dpy, bitmap);
    var black = std.mem.zeroes(c.XColor);
    return c.XCreatePixmapCursor(display.dpy, bitmap, bitmap, &black, &black, 0, 0);
}

/// Returns False if there is none with this name.
pub fn wFindCursor(name: [*:0]const u8, cursor: *c.Cursor) c.Bool {
    for (glyphs) |entry| {
        if (std.ascii.eqlIgnoreCase(entry.name, std.mem.span(name))) {
            cursor.* = c.XCreateFontCursor(display.dpy, entry.glyph);
            return c.True;
        }
    }
    return c.False;
}

/// From two files with bitmaps: what is black, and what isn't transparent. Returns
/// False after a warning if one of them can't be used.
pub fn wReadCursor(image_file: [*:0]const u8, mask_file: [*:0]const u8, cursor: *c.Cursor) c.Bool {
    const image = readBitmap(image_file);
    defer if (image) |bitmap| bitmap.free();
    const mask = readBitmap(mask_file);
    defer if (mask) |bitmap| bitmap.free();
    if (image == null or mask == null) return c.False;
    if (image.?.width != mask.?.width or image.?.height != mask.?.height) {
        common.warning(@src(), common.tr("the bitmaps \"%s\" and \"%s\" have different sizes"), .{ image_file, mask_file });
        return c.False;
    }

    var black = std.mem.zeroes(c.XColor);
    var white = std.mem.zeroes(c.XColor);
    white.red = 0xffff;
    white.green = 0xffff;
    white.blue = 0xffff;
    cursor.* = c.XCreatePixmapCursor(
        display.dpy,
        image.?.pixmap,
        mask.?.pixmap,
        &black,
        &white,
        @intCast(@max(0, image.?.hot_x)),
        @intCast(@max(0, image.?.hot_y)),
    );
    return c.True;
}

const Bitmap = struct {
    pixmap: c.Pixmap,
    width: c_uint,
    height: c_uint,
    // -1 if the file doesn't say
    hot_x: c_int,
    hot_y: c_int,

    fn free(bitmap: Bitmap) void {
        _ = c.XFreePixmap(display.dpy, bitmap.pixmap);
    }
};

fn readBitmap(name: [*:0]const u8) ?Bitmap {
    var bitmap: Bitmap = undefined;
    const root = c.XDefaultRootWindow(display.dpy);
    switch (c.XReadBitmapFile(display.dpy, root, name, &bitmap.width, &bitmap.height, &bitmap.pixmap, &bitmap.hot_x, &bitmap.hot_y)) {
        c.BitmapSuccess => return bitmap,
        c.BitmapFileInvalid => common.warning(@src(), common.tr("\"%s\" is not a valid bitmap file"), .{name}),
        c.BitmapNoMemory => common.warning(@src(), common.tr("out of memory reading bitmap file \"%s\""), .{name}),
        else => common.warning(@src(), common.tr("failed to open bitmap file \"%s\""), .{name}),
    }
    return null;
}

/// From now on, instead of the one that there was.
pub fn wUseCursor(screen: *const screens.Screen, which: Shape, cursor: c.Cursor) void {
    if (cursors[which] != c.None) _ = c.XFreeCursor(display.dpy, cursors[which]);
    cursors[which] = cursor;
    if (which == shapes.root and cursor != c.None) wShowCursor(screen.root_win, which);
}

/// While the pointer is in this window.
pub fn wShowCursor(window: c.Window, which: Shape) void {
    _ = c.XDefineCursor(display.dpy, window, cursors[which]);
}

/// For calls of X.
pub fn wCursorOf(which: Shape) c.Cursor {
    return cursors[which];
}
