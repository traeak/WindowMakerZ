//! The shapes of the pointer. Everybody else says which one of them (WCUR_...) should
//! be shown, and the configuration says what it looks like.

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const c = common.c;

/// None shows the one of the window behind.
var cursors: [c.WCUR_LAST]c.Cursor = @splat(c.None);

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
        .{ c.WCUR_ROOT, c.XC_left_ptr },
        .{ c.WCUR_ARROW, c.XC_top_left_arrow },
        .{ c.WCUR_MOVE, c.XC_fleur },
        .{ c.WCUR_RESIZE, c.XC_sizing },
        .{ c.WCUR_TOPLEFTRESIZE, c.XC_top_left_corner },
        .{ c.WCUR_TOPRIGHTRESIZE, c.XC_top_right_corner },
        .{ c.WCUR_BOTTOMLEFTRESIZE, c.XC_bottom_left_corner },
        .{ c.WCUR_BOTTOMRIGHTRESIZE, c.XC_bottom_right_corner },
        .{ c.WCUR_VERTICALRESIZE, c.XC_sb_v_double_arrow },
        .{ c.WCUR_HORIZONRESIZE, c.XC_sb_h_double_arrow },
        .{ c.WCUR_WAIT, c.XC_watch },
        .{ c.WCUR_QUESTION, c.XC_question_arrow },
        .{ c.WCUR_TEXT, c.XC_xterm },
        .{ c.WCUR_SELECT, c.XC_cross },
        .{ c.WCUR_CAPTURE, c.XC_crosshair },
    };
    inline for (first) |entry| cursors[entry[0]] = c.XCreateFontCursor(display.dpy, entry[1]);
    cursors[c.WCUR_EMPTY] = createEmpty();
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
pub fn wUseCursor(screen: *const c.WScreen, which: c.w_cursor, cursor: c.Cursor) void {
    if (cursors[which] != c.None) _ = c.XFreeCursor(display.dpy, cursors[which]);
    cursors[which] = cursor;
    if (which == c.WCUR_ROOT and cursor != c.None) wShowCursor(screen.root_win, which);
}

/// While the pointer is in this window.
pub fn wShowCursor(window: c.Window, which: c.w_cursor) void {
    _ = c.XDefineCursor(display.dpy, window, cursors[which]);
}

/// For calls of X.
pub fn wCursorOf(which: c.w_cursor) c.Cursor {
    return cursors[which];
}
