//! What happens to an icon that is thrown away: it falls down the screen in pieces.

const common = @import("../common.zig");
const cores = @import("window.zig");
const display = @import("display.zig");
const c = common.c;
const events = @import("events.zig");
const preferences = @import("../preferences.zig");
const screens = @import("../screen.zig");
const cast = common.cast;

const enabled = @hasDecl(c, "NORMAL_ICON_KABOOM");
const piece_size = c.ICON_KABOOM_PIECE_SIZE;
const most_pieces = (64 / piece_size) * (64 / piece_size);

/// Horizontal positions have this many bits below the pixel.
const precision = 4;

const Piece = struct {
    column: i32,
    row: i32,
    x: i32,
    y: i32,
    speed_x: i32,
    speed_y: i32,
    gone: bool = false,

    fn left(piece: Piece) i32 {
        return piece.x >> precision;
    }

    /// Returns false when it has left the screen.
    fn move(piece: *Piece, screen: *const screens.Screen) bool {
        piece.x += piece.speed_x;
        piece.y += piece.speed_y;
        piece.speed_y += 1;
        return piece.left() >= -@as(i32, preferences.icon_size) and
            piece.left() <= screen.scr_width and piece.y < screen.scr_height;
    }
};

/// Hides the window, which is at x and y on the screen. Returns when it is over, or
/// when somebody presses a button.
pub fn wExplode(core: *const cores.Core, x: c_int, y: c_int) void {
    const screen: *const screens.Screen = core.screen_ptr;
    const root = screen.root_win;
    // Pixels can only be copied to the root window if it has the same ones
    if (!enabled or screen.w_depth != screen.depth) {
        _ = c.XUnmapWindow(display.dpy, core.window);
        return;
    }

    const size: c_uint = @intCast(preferences.icon_size);
    const gc = screen.rcontext.*.copy_gc;
    _ = c.XSetClipMask(display.dpy, gc, c.None);
    const picture = c.XCreatePixmap(display.dpy, root, size, size, cast(c_uint, screen.depth));
    defer _ = c.XFreePixmap(display.dpy, picture);
    _ = c.XCopyArea(display.dpy, core.window, picture, gc, 0, 0, size, size, 0, 0);

    var storage: [most_pieces]Piece = undefined;
    const pieces = breakUp(&storage, x, y);
    _ = c.XUnmapWindow(display.dpy, core.window);

    var left = pieces.len;
    while (left > 0) {
        var event: c.XEvent = undefined;
        if (events.take(c.ButtonPress, c.None, &event)) {
            events.putBack(&event);
            _ = c.XClearWindow(display.dpy, root);
            break;
        }
        for (pieces) |*piece| {
            if (piece.gone) continue;
            _ = c.XClearArea(display.dpy, root, piece.left(), piece.y, piece_size, piece_size, c.False);
            if (piece.move(screen)) {
                const from_x = piece.column * piece_size;
                const from_y = piece.row * piece_size;
                _ = c.XCopyArea(display.dpy, picture, root, gc, from_x, from_y, piece_size, piece_size, piece.left(), piece.y);
            } else {
                piece.gone = true;
                left -= 1;
            }
        }
        _ = c.XFlush(display.dpy);
        common.sleep(c.MINIATURIZE_ANIMATION_DELAY_Z * 2);
    }
}

/// About a half of the squares, each with a speed of its own.
fn breakUp(storage: []Piece, x: i32, y: i32) []Piece {
    const per_side: usize = @intCast(@divTrunc(preferences.icon_size, piece_size));
    var count: usize = 0;
    for (0..per_side) |column| for (0..per_side) |row| {
        if (count == storage.len) break;
        if (@rem(c.rand(), 2) == 0) continue;
        const speed_x = @rem(c.rand(), 1 << (precision + 3)) - (1 << (precision + 2));
        const speed_y = -15 - @rem(c.rand(), 7);
        storage[count] = .{
            .column = @intCast(column),
            .row = @intCast(row),
            .x = (x + @as(i32, @intCast(column)) * piece_size) << precision,
            .y = y + @as(i32, @intCast(row)) * piece_size,
            .speed_x = speed_x,
            .speed_y = speed_y,
        };
        count += 1;
    };
    return storage[0..count];
}
