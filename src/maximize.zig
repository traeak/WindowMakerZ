//! Makes windows as large as possible in some directions, and moves them to other monitors.

const std = @import("std");
const common = @import("common.zig");
const directions = @import("directions.zig");
const geometry = @import("geometry.zig");
const heads = @import("heads.zig");
const notifications = @import("notifications.zig");
const placement = @import("placement.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const shade = @import("shade.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const x11_client = @import("x11/client.zig");
const xinerama = @import("xinerama.zig");
const c = common.c;
const cast = common.cast;
const hasAttribute = common.hasAttribute;
const Window = windows.Window;

/// The numbers may come from programs and settings, so all of this wraps.
const Place = struct {
    x: c_int,
    y: c_int,
    width: c_uint,
    height: c_uint,
};

fn unsigned(number: c_int) c_uint {
    return @bitCast(number);
}

fn half(size: c_uint) c_int {
    return @bitCast(size / 2);
}

fn changed(window: *Window) void {
    notifications.changed_state.tell(.{ .window = window });
}

/// For the time after it.
fn saveGeometry(window: *Window, only: struct { x: bool = false, y: bool = false, width: bool = false, height: bool = false }) void {
    const old = &window.old_geometry;
    const has_width = old.width != 0;
    const has_height = old.height != 0;
    if (only.x or !has_width) old.x = window.frame_x;
    if (only.y or !has_height) old.y = window.frame_y;
    if (only.width or !has_width) old.width = window.client.width;
    if (only.height or !has_height) old.height = window.client.height;
}

/// Where it was, or where it is if that is not known or on another monitor.
fn geometryBefore(window: *Window) Place {
    const old = window.old_geometry;
    const head = xinerama.wGetHeadForRect(window.screen_ptr, .{
        .pos = .{ .x = old.x, .y = old.y },
        .size = .{ .width = @bitCast(old.width), .height = @bitCast(old.height) },
    });
    const is_same_head = xinerama.wGetHeadForWindow(window) == head;
    return .{
        .x = if (is_same_head and (old.x != 0 or old.width != 0)) old.x else window.frame_x,
        .y = if (is_same_head and (old.y != 0 or old.height != 0)) old.y else window.frame_y,
        .width = if (old.width != 0) old.width else window.client.width,
        .height = if (old.height != 0) old.height else window.client.height,
    };
}

/// The user moved or resized the window. That counts for the direction in which it is not
/// maximized.
pub fn update_saved_geometry(window: *Window) void {
    const now: c_int = window.flags.maximized;
    if (now == 0 or now & directions.maximus != 0) return;
    const across = now & directions.horizontal != 0;
    const upright = now & directions.vertical != 0;
    if (across and upright) return;
    if (across) saveGeometry(window, .{ .y = true });
    if (upright) saveGeometry(window, .{ .x = true });
}

/// The monitor matters only if the user did not do this with the mouse.
pub fn wMaximizeWindow(window: *Window, requested: c_int, wanted_head: c_int) void {
    if (!common.isResizable(window)) return;
    const screen: *screens.Screen = window.screen_ptr;
    const borders: c_int = if (common.hasBorder(window)) screen.frame_border_width * 2 else 0;
    const covers_all = hasAttribute(window, "full_maximize");

    if (preferences.drag_maximized_window == preferences.maximized_drag.no_move) window.client_flags.no_movable = true;
    if (window.flags.maximized == 0) saveGeometry(window, .{ .x = true, .y = true, .width = true, .height = true });

    const head = if (requested & (directions.ignore_monitors | directions.keyboard) == 0)
        xinerama.wGetHeadForPointerLocation(screen)
    else
        wanted_head;
    var whole: geometry.Area = .{ .x1 = 0, .y1 = 0, .x2 = screen.scr_width, .y2 = screen.scr_height };
    const usable = xinerama.wGetUsableAreaForHead(screen, head, &whole, c.True);
    const area = if (covers_all) whole else usable;

    if (window.flags.shaded) {
        window.flags.skip_next_animation = true;
        shade.wUnshadeWindow(window);
    }

    const wanted = requested & directions.all;
    const frame = window.frame;
    const top: c_int = frame.*.top_width;
    const bottom: c_int = frame.*.bottom_width;

    var place: Place = undefined;
    if (wanted & directions.maximus != 0) {
        place = withoutOverlap(window, area);
        place.width -%= unsigned(borders);
        place.height -%= unsigned(borders);
        if (covers_all and place.y == 0) {
            place.height +%= unsigned(bottom - 1);
            place.y -= top;
        }
        window.maximus_x = place.x;
        window.maximus_y = place.y;
        window.flags.old_maximized |= directions.maximus;
    } else {
        place = placeFor(window, wanted, area, borders);
        if (wanted & directions.vertical != 0 and covers_all and place.y == 0) place.y -= top;
    }
    if (!covers_all and wanted != directions.maximus and wanted != directions.horizontal) {
        place.height -%= unsigned(top + bottom);
    }

    window.flags.maximized = if (wanted == 0 and window.flags.old_maximized & directions.maximus != 0)
        directions.maximus
    else
        cast(u16, wanted);

    windowplace.wWindowConstrainSize(window, &place.width, &place.height);
    windowplace.wWindowCropSize(window, unsigned(area.x2 - area.x1), unsigned(area.y2 - area.y1), &place.width, &place.height);
    windowplace.wWindowConfigure(window, place.x, place.y, @bitCast(place.width), @bitCast(place.height));
    x11_client.wWindowSynthConfigureNotify(window);
    changed(window);
}

fn placeFor(window: *const Window, wanted: c_int, area: geometry.Area, borders: c_int) Place {
    const d = directions;
    const old = window.old_geometry;
    const frame = window.frame;
    const core = frame.*.core;
    const width = area.x2 - area.x1;
    const height = area.y2 - area.y1;
    const half_width = @divTrunc(width, 2);
    const half_height = @divTrunc(height, 2);
    const old_width = if (old.width != 0) old.width else unsigned(core.*.width);
    const old_height = if (old.height != 0) old.height else unsigned(core.*.height);

    var place: Place = undefined;
    if (wanted & d.central != 0) {
        // At the edge if it is too large
        if (core.*.height > height) {
            place.y = area.y1;
            place.height = unsigned(height - borders);
        } else {
            place.height = old_height +% unsigned(@as(c_int, frame.*.top_width) + frame.*.bottom_width);
            place.y = area.y1 +% half_height -% half(place.height);
        }
        if (core.*.width > width) {
            place.x = area.x1;
            place.width = unsigned(width - borders);
        } else {
            place.width = old_width;
            place.x = area.x1 +% half_width -% half(place.width);
        }
    }
    if (wanted & (d.horizontal | d.left | d.right | d.maximus | d.central) == 0) {
        place.width = old_width;
        place.x = if (old.x != 0) old.x else window.frame_x;
    }
    if (wanted & (d.vertical | d.top | d.bottom | d.maximus | d.central) == 0) {
        place.height = old_height;
        place.y = if (old.y != 0) old.y else window.frame_y;
    }

    if (wanted & (d.left | d.right) != 0) {
        place.width = unsigned(half_width - borders);
        place.x = if (wanted & d.left != 0) area.x1 else area.x1 + half_width;
        if (wanted & d.central != 0) place.y = area.y1 +% half_height -% half(old.height);
    }
    if (wanted & (d.top | d.bottom) != 0) {
        place.height = unsigned(half_height - borders);
        place.y = if (wanted & d.top != 0) area.y1 else area.y1 + half_height;
        if (wanted & d.central != 0) place.x = area.x1 +% half_width -% half(old.width);
    }
    if (wanted & d.horizontal != 0) {
        place.width = unsigned(width - borders);
        place.x = area.x1;
    }
    if (wanted & d.vertical != 0) {
        place.height = unsigned(height - borders);
        place.y = area.y1;
    }
    return place;
}

const Edges = struct {
    left: c_int,
    right: c_int,
    top: c_int,
    bottom: c_int,

    fn of(window: *const Window) Edges {
        const core = window.frame.*.core;
        return from(window.frame_x, window.frame_y, core.*.width, core.*.height);
    }

    fn from(x: c_int, y: c_int, width: c_int, height: c_int) Edges {
        return .{ .left = x, .right = x +% width, .top = y, .bottom = y +% height };
    }

    /// Whether they are above or below each other, at least in part.
    fn sharesColumns(edges: Edges, other: Edges) bool {
        return placement.calcIntersectionLength(edges.left, edges.right -% edges.left, other.left, other.right -% other.left) != 0;
    }
};

/// The other windows that one can see.
const Others = struct {
    next: ?*Window,
    workspace: c_int,

    /// Those that had the focus before it.
    fn of(window: *const Window) Others {
        return .{ .next = window.prev, .workspace = window.screen_ptr.*.current_workspace };
    }

    fn edges(others: *Others) ?Edges {
        while (others.next) |window| {
            others.next = window.prev;
            if (window.frame.*.workspace != others.workspace) continue;
            if (window.flags.miniaturized or window.flags.hidden) continue;
            return .of(window);
        }
        return null;
    }
};

/// As large as possible without overlapping other windows, except those that it overlaps
/// already.
fn withoutOverlap(window: *Window, area: geometry.Area) Place {
    const start: Edges = if (window.flags.maximized != 0) start: {
        const old = geometryBefore(window);
        break :start .from(old.x, old.y, @bitCast(old.width), @bitCast(old.height));
    } else .of(window);

    var around: c_int = if (common.hasBorder(window)) 2 * window.screen_ptr.*.frame_border_width else 0;
    if (common.hasTitlebar(window)) around += window.frame.*.top_width;
    if (common.hasResizebar(window)) around += window.frame.*.bottom_width;

    // Up and down first
    var free: Edges = .{ .left = area.x1, .right = area.x2, .top = area.y1, .bottom = area.y2 };
    var above_or_below: Others = .of(window);
    while (above_or_below.edges()) |other| {
        if (!start.sharesColumns(other)) continue;
        if (other.bottom < start.top and other.bottom > free.top) free.top = other.bottom + 1;
        if (start.bottom < other.top and other.top < free.bottom) free.bottom = other.top - 1;
    }
    // Then to the sides, with the new height
    var beside: Others = .of(window);
    const height = free.bottom -% free.top -% around;
    while (beside.edges()) |other| {
        if (placement.calcIntersectionLength(free.top, height, other.top, other.bottom -% other.top) == 0) continue;
        if (other.right < start.left and other.right > free.left) free.left = other.right + 1;
        if (start.right < other.left and other.left < free.right) free.right = other.left - 1;
    }
    return .{
        .x = free.left,
        .y = free.top,
        .width = unsigned(free.right -% free.left),
        .height = unsigned(height -% 1),
    };
}

/// The user asked for these directions, which can also end some of them.
pub fn handleMaximize(window: *Window, asked: c_int) void {
    const current: c_int = window.flags.maximized;
    const requested = asked & directions.all;
    const how = asked & ~directions.all;
    const head = xinerama.wGetHeadForWindow(window);
    const alternate = preferences.alt_half_maximize != 0;

    if (requested != current) return switch (directions.change(current, requested, alternate)) {
        .unmaximize => wUnmaximizeWindow(window),
        .maximize => |wanted| wMaximizeWindow(window, wanted | how, head),
        .maximize_here => |wanted| wMaximizeWindow(window, wanted | directions.keyboard, head),
    };

    // The same again
    if (window.flags.old_maximized & directions.maximus != 0 and requested & directions.maximus == 0) {
        return wMaximizeWindow(window, directions.maximus | how, head);
    }
    const everything = directions.horizontal | directions.vertical;
    if (alternate and current & everything == everything) return wUnmaximizeWindow(window);
    if (preferences.move_half_max_between_heads != 0) if (directions.beyond(current)) |next| {
        const other = xinerama.wGetHeadRelativeToCurrentHead(window.screen_ptr, head, next.direction);
        if (other != -1) return wMaximizeWindow(window, next.becomes | how | directions.keyboard, other);
    };
    if (!alternate) wUnmaximizeWindow(window);
}

pub fn wUnmaximizeWindow(window: *Window) void {
    if (window.flags.maximized == 0) return;
    if (window.flags.shaded) {
        window.flags.skip_next_animation = true;
        shade.wUnshadeWindow(window);
    }
    if (preferences.drag_maximized_window == preferences.maximized_drag.no_move) window.client_flags.no_movable = false;

    var place = geometryBefore(window);
    if (window.flags.maximized & directions.maximus != 0) {
        // As far as it was moved since
        place.x +%= window.frame_x -% window.maximus_x;
        place.y +%= window.frame_y -% window.maximus_y;
    }
    window.flags.maximized = 0;
    window.flags.old_maximized = 0;
    windowplace.wWindowConfigure(window, place.x, place.y, @bitCast(place.width), @bitCast(place.height));
    x11_client.wWindowSynthConfigureNotify(window);
    changed(window);
}

pub const Order = enum { clockwise, counterclockwise };

/// To the next monitor, at the same place there. It is not maximized anymore, so that one
/// can maximize it there.
pub fn moveToNextMonitor(window: *Window, order: Order) void {
    const screen: *screens.Screen = window.screen_ptr;
    const head = xinerama.wGetHeadForWindow(window);
    const tries: [4]heads.Direction = switch (order) {
        .clockwise => .{ .right, .down, .left, .up },
        .counterclockwise => .{ .left, .up, .right, .down },
    };
    const next = for (tries) |direction| {
        const found = xinerama.wGetHeadRelativeToCurrentHead(screen, head, direction);
        if (found != -1) break found;
    } else return;

    var whole: geometry.Area = .{ .x1 = 0, .y1 = 0, .x2 = screen.scr_width, .y2 = screen.scr_height };
    const from = xinerama.wGetUsableAreaForHead(screen, head, &whole, c.True);
    const to = xinerama.wGetUsableAreaForHead(screen, next, &whole, c.True);
    const width: c_int = @bitCast(window.client.width);
    const height: c_int = @bitCast(window.client.height);
    const x = inside(to.x1 +% (window.frame_x -% from.x1), to.x1, to.x2, width);
    const y = inside(to.y1 +% (window.frame_y -% from.y1), to.y1, to.y2, height);

    window.flags.maximized = 0;
    windowplace.wWindowConfigure(window, x, y, width, height);
}

/// At least where it begins.
fn inside(place: c_int, first: c_int, last: c_int, size: c_int) c_int {
    return @max(first, if (place > last) last -% size else place);
}
