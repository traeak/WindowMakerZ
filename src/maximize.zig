//! Makes windows as large as possible in some directions, and moves them to other monitors.

const common = @import("common.zig");
const directions = @import("directions.zig");
const fullscreen = @import("fullscreen.zig");
const geometry = @import("geometry.zig");
const heads = @import("heads.zig");
const notifications = @import("notifications.zig");
const placement = @import("placement.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const shadows = @import("shadow.zig");
const shade = @import("shade.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const x11_client = @import("x11/client.zig");
const xinerama = @import("xinerama.zig");
const hasAttribute = common.hasAttribute;
const Directions = directions.Directions;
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
    const now = window.flags.maximized;
    if (now.maximus or (now.horizontal and now.vertical)) return;
    if (now.horizontal) saveGeometry(window, .{ .y = true });
    if (now.vertical) saveGeometry(window, .{ .x = true });
}

/// On the monitor with the pointer if `wanted_head` is null.
pub fn wMaximizeWindow(window: *Window, wanted: Directions, wanted_head: ?c_int) void {
    if (!common.isResizable(window)) return;
    const screen: *screens.Screen = window.screen_ptr;

    if (preferences.drag_maximized_window == .no_move) window.client_flags.no_movable = true;
    if (!window.flags.maximized.any()) saveGeometry(window, .{ .x = true, .y = true, .width = true, .height = true });

    if (window.flags.shaded) {
        window.flags.skip_next_animation = true;
        shade.wUnshadeWindow(window);
    }
    cover(window, wanted, wanted_head orelse xinerama.wGetHeadForPointerLocation(screen));
}

/// After a change of the monitors. It stays on the one where it is, and shaded if it was.
pub fn fitAgain(window: *Window) void {
    if (!window.flags.maximized.any()) return;
    window.flags.monitors_changed = true;
    fitToShadow(window);
}

/// The shadow that the program draws has another size now.
pub fn fitToShadow(window: *Window) void {
    if (!window.flags.maximized.any()) return;
    // Fullscreen ones are not resizable, and come here again when they leave it
    if (!common.isResizable(window)) return;
    // The size of a shaded window would replace it
    const old = window.old_geometry;
    cover(window, window.flags.maximized, xinerama.wGetHeadForWindow(window));
    window.old_geometry = old;
}

fn cover(window: *Window, wanted: Directions, head: c_int) void {
    const screen: *screens.Screen = window.screen_ptr;
    const borders: c_int = if (common.hasBorder(window)) screen.frame_border_width * 2 else 0;
    const covers_all = hasAttribute(window, "full_maximize");
    var whole: geometry.Area = .{ .x1 = 0, .y1 = 0, .x2 = screen.scr_width, .y2 = screen.scr_height };
    const usable = xinerama.wGetUsableAreaForHead(screen, head, &whole, true);
    const area = if (covers_all) whole else usable;

    const frame = window.frame.?;
    const top: c_int = frame.top_width;
    const bottom: c_int = frame.bottom_width;

    var place: Place = undefined;
    if (wanted.maximus) {
        place = withoutOverlap(window, area);
        place.width -%= unsigned(borders);
        place.height -%= unsigned(borders);
        if (covers_all and place.y == 0) {
            place.height +%= unsigned(bottom - 1);
            place.y -= top;
        }
        window.maximus_x = place.x;
        window.maximus_y = place.y;
        window.flags.old_maximized.maximus = true;
    } else {
        place = placeFor(window, wanted, area, borders);
        if (wanted.vertical and covers_all and place.y == 0) place.y -= top;
    }
    if (!covers_all and !wanted.is(.{ .maximus = true }) and !wanted.is(.{ .horizontal = true })) {
        place.height -%= unsigned(top + bottom);
    }

    window.flags.maximized = if (!wanted.any() and window.flags.old_maximized.maximus) .{ .maximus = true } else wanted;

    // The shadow is outside of the area
    const shadow = shadows.of(window);
    if (wanted.hasAny(.{ .horizontal = true, .left = true, .right = true, .maximus = true })) {
        place.x -= shadow.left;
        place.width +%= unsigned(shadow.width());
    }
    if (wanted.hasAny(.{ .vertical = true, .top = true, .bottom = true, .maximus = true })) {
        place.y -= shadow.top;
        place.height +%= unsigned(shadow.height());
    }

    windowplace.wWindowConstrainSize(window, &place.width, &place.height);
    windowplace.wWindowCropSize(window, unsigned(area.x2 - area.x1 + shadow.width()), unsigned(area.y2 - area.y1 + shadow.height()), &place.width, &place.height);
    windowplace.wWindowConfigure(window, place.x, place.y, @bitCast(place.width), @bitCast(place.height));
    x11_client.wWindowSynthConfigureNotify(window);
    changed(window);
}

fn placeFor(window: *const Window, wanted: Directions, area: geometry.Area, borders: c_int) Place {
    const old = window.old_geometry;
    const frame = window.frame.?;
    const core = frame.core;
    const width = area.x2 - area.x1;
    const height = area.y2 - area.y1;
    const half_width = @divTrunc(width, 2);
    const half_height = @divTrunc(height, 2);
    const old_width = if (old.width != 0) old.width else unsigned(core.width);
    const old_height = if (old.height != 0) old.height else unsigned(core.height);

    var place: Place = undefined;
    if (wanted.central) {
        // At the edge if it is too large
        if (core.height > height) {
            place.y = area.y1;
            place.height = unsigned(height - borders);
        } else {
            place.height = old_height +% unsigned(@as(c_int, frame.top_width) + frame.bottom_width);
            place.y = area.y1 +% half_height -% half(place.height);
        }
        if (core.width > width) {
            place.x = area.x1;
            place.width = unsigned(width - borders);
        } else {
            place.width = old_width;
            place.x = area.x1 +% half_width -% half(place.width);
        }
    }
    if (!wanted.hasAny(.{ .horizontal = true, .left = true, .right = true, .maximus = true, .central = true })) {
        place.width = old_width;
        place.x = if (old.x != 0) old.x else window.frame_x;
    }
    if (!wanted.hasAny(.{ .vertical = true, .top = true, .bottom = true, .maximus = true, .central = true })) {
        place.height = old_height;
        place.y = if (old.y != 0) old.y else window.frame_y;
    }

    if (wanted.left or wanted.right) {
        place.width = unsigned(half_width - borders);
        place.x = if (wanted.left) area.x1 else area.x1 + half_width;
        if (wanted.central) place.y = area.y1 +% half_height -% half(old.height);
    }
    if (wanted.top or wanted.bottom) {
        place.height = unsigned(half_height - borders);
        place.y = if (wanted.top) area.y1 else area.y1 + half_height;
        if (wanted.central) place.x = area.x1 +% half_width -% half(old.width);
    }
    if (wanted.horizontal) {
        place.width = unsigned(width - borders);
        place.x = area.x1;
    }
    if (wanted.vertical) {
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
        const seen = shadows.visiblePart(window);
        return from(@intCast(seen.x), @intCast(seen.y), @intCast(seen.w), @intCast(seen.h));
    }

    fn from(x: c_int, y: c_int, width: c_int, height: c_int) Edges {
        return .{ .left = x, .right = x +% width, .top = y, .bottom = y +% height };
    }

    /// Whether they are above or below each other, at least in part.
    fn sharesColumns(edges: Edges, other: Edges) bool {
        return placement.calcIntersectionLength(edges.left, edges.right -% edges.left, other.left, other.right -% other.left) != 0;
    }
};

/// The other windows that one can see with it.
const Others = struct {
    next: ?*Window,
    workspace: c_int,

    /// Those that had the focus before it.
    fn of(window: *const Window) Others {
        const current = workspaces.near(window);
        return .{ .next = window.prev, .workspace = if (common.isOmnipresent(window)) current else window.frame.?.workspace };
    }

    fn edges(others: *Others) ?Edges {
        while (others.next) |window| {
            others.next = window.prev;
            if (window.frame.?.workspace != others.workspace) continue;
            if (window.flags.miniaturized or window.flags.hidden) continue;
            return .of(window);
        }
        return null;
    }
};

/// As large as possible without overlapping other windows, except those that it overlaps
/// already.
fn withoutOverlap(window: *Window, area: geometry.Area) Place {
    const start: Edges = if (window.flags.maximized.any()) start: {
        const old = geometryBefore(window);
        break :start .from(old.x, old.y, @bitCast(old.width), @bitCast(old.height));
    } else .of(window);

    var around: c_int = if (common.hasBorder(window)) 2 * window.screen_ptr.frame_border_width else 0;
    if (common.hasTitlebar(window)) around += window.frame.?.top_width;
    if (common.hasResizebar(window)) around += window.frame.?.bottom_width;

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

/// With the keyboard, the window stays on its monitor. With the mouse, it goes to the one with
/// the pointer.
pub const By = enum { keyboard, mouse };

/// The user asked for these directions, which can also end some of them.
pub fn handleMaximize(window: *Window, requested: Directions, by: By) void {
    const current = window.flags.maximized;
    const own_head = xinerama.wGetHeadForWindow(window);
    const head = if (by == .keyboard) own_head else null;
    const alternate = preferences.alt_half_maximize;

    if (!requested.is(current)) return switch (directions.change(current, requested, alternate)) {
        .unmaximize => wUnmaximizeWindow(window),
        .maximize => |wanted| wMaximizeWindow(window, wanted, head),
        .maximize_here => |wanted| wMaximizeWindow(window, wanted, own_head),
    };

    // The same again
    if (window.flags.old_maximized.maximus and !requested.maximus) {
        return wMaximizeWindow(window, .{ .maximus = true }, head);
    }
    if (alternate and current.hasAll(.both)) return wUnmaximizeWindow(window);
    if (preferences.move_half_max_between_heads) if (directions.beyond(current)) |next| {
        const other = xinerama.wGetHeadRelativeToCurrentHead(window.screen_ptr, own_head, next.direction);
        if (other != -1) return wMaximizeWindow(window, next.becomes, other);
    };
    if (!alternate) wUnmaximizeWindow(window);
}

pub fn wUnmaximizeWindow(window: *Window) void {
    if (!window.flags.maximized.any()) return;
    if (window.flags.shaded) {
        window.flags.skip_next_animation = true;
        shade.wUnshadeWindow(window);
    }
    if (preferences.drag_maximized_window == .no_move) window.client_flags.no_movable = false;

    var place = geometryBefore(window);
    if (window.flags.maximized.maximus) {
        // As far as it was moved since
        place.x +%= window.frame_x -% window.maximus_x;
        place.y +%= window.frame_y -% window.maximus_y;
    }
    window.flags.maximized = .none;
    window.flags.old_maximized = .none;
    windowplace.wWindowConfigure(window, place.x, place.y, @bitCast(place.width), @bitCast(place.height));
    // The place may be gone
    if (window.flags.monitors_changed) windowplace.bringInside(window);
    window.flags.monitors_changed = false;
    x11_client.wWindowSynthConfigureNotify(window);
    changed(window);
}

/// To about the same place on another monitor. It stays maximized or fullscreen.
pub fn moveToMonitor(window: *Window, head: c_int) void {
    const screen: *screens.Screen = window.screen_ptr;
    const flags = &window.flags;
    var whole: geometry.Area = undefined;
    const from = xinerama.wGetUsableAreaForHead(screen, xinerama.wGetHeadForWindow(window), &whole, true);
    const to = xinerama.wGetUsableAreaForHead(screen, head, &whole, true);
    if (flags.fullscreen or flags.maximized.any()) return moveBy(window, to.x1 -% from.x1, to.y1 -% from.y1);

    const border = if (common.hasBorder(window)) screen.frame_border_width else 0;
    const shadow = shadows.of(window);
    var width: c_int = @bitCast(window.client.width);
    var height: c_int = @bitCast(window.client.height);
    if (common.isResizable(window) and !flags.shaded) {
        const frame = window.frame.?;
        width = @min(width, to.x2 -% to.x1 -% 2 * border +% shadow.width());
        height = @min(height, to.y2 -% to.y1 -% 2 * border -% frame.top_width -% frame.bottom_width +% shadow.height());
    }
    const x = inside(to.x1 +% (window.frame_x +% shadow.left -% from.x1), to.x1, to.x2 -% 2 * border, width -% shadow.width()) -% shadow.left;
    const y = inside(to.y1 +% (window.frame_y +% shadow.top -% from.y1), to.y1, to.y2 -% 2 * border, window.frame.?.core.height -% shadow.height()) -% shadow.top;
    windowplace.wWindowConfigure(window, x, y, width, height);
}

/// The monitor has moved, or the window moves to one. The places where it goes back to come
/// along.
pub fn moveBy(window: *Window, dx: c_int, dy: c_int) void {
    window.old_geometry.x +%= dx;
    window.old_geometry.y +%= dy;
    window.bfs_geometry.x +%= dx;
    window.bfs_geometry.y +%= dy;
    windowplace.wWindowConfigure(window, window.frame_x +% dx, window.frame_y +% dy, @bitCast(window.client.width), @bitCast(window.client.height));
    if (window.flags.fullscreen) fullscreen.fitAgain(window) else fitAgain(window);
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
    const from = xinerama.wGetUsableAreaForHead(screen, head, &whole, true);
    const to = xinerama.wGetUsableAreaForHead(screen, next, &whole, true);
    const width: c_int = @bitCast(window.client.width);
    const height: c_int = @bitCast(window.client.height);
    const shadow = shadows.of(window);
    const x = inside(to.x1 +% (window.frame_x +% shadow.left -% from.x1), to.x1, to.x2, width -% shadow.width()) -% shadow.left;
    const y = inside(to.y1 +% (window.frame_y +% shadow.top -% from.y1), to.y1, to.y2, height -% shadow.height()) -% shadow.top;

    window.flags.maximized = .none;
    windowplace.wWindowConfigure(window, x, y, width, height);
}

/// At least where it begins.
fn inside(place: c_int, first: c_int, last: c_int, size: c_int) c_int {
    return @max(first, if (place > last -% size) last -% size else place);
}
