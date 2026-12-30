//! Lines over everything on the screen, while something is dragged or moves by
//! itself. They invert what is there, so drawing the same ones again removes them.
//! The server has to be grabbed until then, or programs would draw in between.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;
const colors = @import("colors.zig");
const display = @import("display.zig");
const geometry = @import("../geometry.zig");
const screens = @import("../screen.zig");
const cast = common.cast;

pub const Outline = struct {
    frame: c.GC,
    /// Has round ends, and the font.
    line: c.GC,
    font: ?*c.XFontStruct,

    fn of(screen: *const screens.Screen) *const Outline {
        return @ptrCast(@alignCast(screen.outline));
    }
};

pub fn wInitOutline(screen: *screens.Screen) void {
    var color: c.RColor = undefined;
    const pixel = if (colors.wParseColor(c.DEF_FRAME_COLOR, &color) != 0) colors.Look.of(screen).pixel(color) else 0;
    const visual: *const c.Visual = c.XDefaultVisual(display.dpy, screen.screen);
    const outline = common.gpa.create(Outline) catch common.oom();

    var values = std.mem.zeroes(c.XGCValues);
    values.function = c.GXxor;
    values.subwindow_mode = c.IncludeInferiors;
    values.graphics_exposures = c.False;
    const mask = c.GCFunction | c.GCSubwindowMode | c.GCGraphicsExposures | c.GCForeground | c.GCLineWidth;

    values.foreground = if (pixel == 0) 1 else pixel;
    values.line_width = c.DEF_FRAME_THICKNESS;
    // With a palette this makes it more likely that the other color is a different
    // one, while not all of its colors are in use
    values.plane_mask = if (visual.class == c.PseudoColor)
        (@as(c_ulong, 1) << @intCast(screen.depth - 1)) | 1
    else
        std.math.maxInt(c_ulong);
    outline.frame = c.XCreateGC(display.dpy, screen.root_win, mask | c.GCPlaneMask, &values);

    // Nothing is inverted with a zero, so it is somewhat arbitrarily 17 then
    values.foreground = if (pixel == 0) 17 else pixel;
    values.line_width = 1;
    values.cap_style = c.CapRound;
    outline.line = c.XCreateGC(display.dpy, screen.root_win, mask | c.GCCapStyle, &values);

    // Only the server can write in this way, so it has to be one of its fonts
    outline.font = c.XLoadQueryFont(display.dpy, "-adobe-helvetica-bold-r-*-*-12-*-*-*-*-*-*-*") orelse
        c.XLoadQueryFont(display.dpy, "fixed");
    if (outline.font) |font| _ = c.XSetFont(display.dpy, outline.line, font.fid);
    screen.outline = @ptrCast(outline);
}

pub fn wToggleRectangle(screen: *const screens.Screen, x: c_int, y: c_int, width: c_int, height: c_int) void {
    _ = c.XDrawRectangle(display.dpy, screen.root_win, Outline.of(screen).frame, x, y, @bitCast(width), @bitCast(height));
}

pub fn wToggleLine(screen: *const screens.Screen, x1: c_int, y1: c_int, x2: c_int, y2: c_int) void {
    _ = c.XDrawLine(display.dpy, screen.root_win, Outline.of(screen).frame, x1, y1, x2, y2);
}

/// From the first corner to the others and back.
pub fn wTogglePolygon(screen: *const screens.Screen, corners: *const [4]geometry.Point) void {
    var points: [5]c.XPoint = undefined;
    for (points[0..4], corners) |*point, corner| point.* = .{ .x = @truncate(corner.x), .y = @truncate(corner.y) };
    points[4] = points[0];
    _ = c.XDrawLines(display.dpy, screen.root_win, Outline.of(screen).frame, &points, points.len, c.CoordModeOrigin);
}

/// Arrows and numbers next to a window, like on a technical drawing, for the height
/// from `top` to `bottom` and the width from `left` to `right`. The numbers are not in
/// pixels. `frame_top` is where the title bar begins.
pub fn wToggleMeasures(
    screen: *const screens.Screen,
    left: c_int,
    right: c_int,
    frame_top: c_int,
    frame_bottom: c_int,
    top: c_int,
    bottom: c_int,
    prefer_right: c.Bool,
    columns: c_int,
    rows: c_int,
) void {
    const outline = Outline.of(screen);
    const font = outline.font orelse return;
    const half_font = @divTrunc(font.ascent + font.descent, 2);
    const distance = 15;

    const room = c.XTextWidth(font, "8888", 4);
    const at_right = (prefer_right != 0 and right < screen.scr_width - room) or left < room;
    const x = if (at_right) right + distance else left - distance;
    const middle_y = @divTrunc(top + bottom, 2);
    draw(screen, &.{
        segment(x - 6, top, x + 10, top),
        segment(x + 2, top + 1, x + 5, top + 7),
        segment(x + 2, top + 1, x - 1, top + 7),
        segment(x + 2, top + 1, x + 2, middle_y - half_font - 1),
    });
    draw(screen, &.{
        segment(x - 6, bottom, x + 10, bottom),
        segment(x + 2, bottom - 1, x + 5, bottom - 7),
        segment(x + 2, bottom - 1, x - 1, bottom - 7),
        segment(x + 2, middle_y + half_font + 2, x + 2, bottom - 1),
    });
    const height: Number = .init(font, rows);
    height.draw(screen, x + 3 - @divTrunc(height.width, 2), middle_y + font.ascent - half_font + 1);

    const y = if (frame_top < distance) frame_bottom + distance else frame_top - distance;
    const middle_x = left + @divTrunc(right - left, 2);
    const width: Number = .init(font, columns);
    const half_width = @divTrunc(width.width, 2);
    draw(screen, &.{
        segment(left, y - 6, left, y + 10),
        segment(left + 7, y - 1, left + 1, y + 2),
        segment(left + 1, y + 2, left + 7, y + 5),
        segment(left + 1, y + 2, middle_x - half_width - 2, y + 2),
    });
    draw(screen, &.{
        segment(right + 1, y - 6, right + 1, y + 10),
        segment(right - 6, y - 1, right, y + 2),
        segment(right, y + 2, right - 6, y + 5),
        segment(middle_x + half_width + 2, y + 2, right, y + 2),
    });
    width.draw(screen, middle_x - half_width + 1, y + font.ascent - half_font + 1);
}

fn segment(x1: c_int, y1: c_int, x2: c_int, y2: c_int) c.XSegment {
    return .{ .x1 = @truncate(x1), .y1 = @truncate(y1), .x2 = @truncate(x2), .y2 = @truncate(y2) };
}

fn draw(screen: *const screens.Screen, segments: []const c.XSegment) void {
    _ = c.XDrawSegments(display.dpy, screen.root_win, Outline.of(screen).line, @constCast(segments.ptr), cast(c_int, segments.len));
}

const Number = struct {
    digits: [16]u8,
    len: c_int,
    width: c_int,

    fn init(font: *c.XFontStruct, value: c_int) Number {
        var number: Number = undefined;
        const text = std.fmt.bufPrint(&number.digits, "{d}", .{value}) catch unreachable;
        number.len = @intCast(text.len);
        number.width = c.XTextWidth(font, text.ptr, number.len);
        return number;
    }

    fn draw(number: *const Number, screen: *const screens.Screen, x: c_int, y: c_int) void {
        _ = c.XDrawString(display.dpy, screen.root_win, Outline.of(screen).line, x, y, &number.digits, number.len);
    }
};
