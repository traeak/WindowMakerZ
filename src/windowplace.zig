//! The size and the place of a window, and its workspace.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const framewin = @import("framewin.zig");
const global = @import("global.zig");
const heads = @import("heads.zig");
const notifications = @import("notifications.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const reserved = @import("reserved.zig");
const screens = @import("screen.zig");
const shadows = @import("shadow.zig");
const windowhints = @import("windowhints.zig");
const c = common.c;
const hasAttribute = common.hasAttribute;
const isOmnipresent = common.isOmnipresent;
const windowsize = @import("windowsize.zig");
const workspaces = @import("workspace.zig");
const workspacesets = @import("workspacesets.zig");
const x11_client = @import("x11/client.zig");
const applications = @import("application.zig");
const icons = @import("icon.zig");
const windows = @import("window.zig");
const xinerama = @import("xinerama.zig");
const Rect = @import("freespace.zig").Rect;

const Window = windows.Window;

pub fn wWindowMap(window: *Window) void {
    cores.wCoreMap(window.frame.?.core);
    if (window.flags.shaded) return;
    x11_client.wClientMapQuietly(window);
    window.flags.mapped = true;
}

pub fn wWindowUnmap(window: *Window) void {
    window.flags.mapped = false;
    // Without an event, which would mean that the program does not want it anymore
    x11_client.wClientUnmapQuietly(window);
    cores.wCoreUnmap(window.frame.?.core);
}

// Its size

/// The nearest size that the program allows, without the frame.
pub fn wWindowConstrainSize(window: *const Window, width: *c_uint, height: *c_uint) void {
    const screen: *const screens.Screen = window.screen_ptr;
    const icon: i64 = preferences.icon_size;
    var limits: windowsize.Limits = .{
        .max = .{ .w = @as(i64, screen.scr_width) * 2, .h = @as(i64, screen.scr_height) * 2 },
        .fallback = .{ .w = screen.scr_width - 2 * icon, .h = screen.scr_height - 2 * icon },
    };
    if (window.normal_hints) |hints| {
        limits.min = .{ .w = @max(1, hints.min_width), .h = @max(1, hints.min_height) };
        limits.max = .{ .w = @min(limits.max.w, hints.max_width), .h = @min(limits.max.h, hints.max_height) };
        if (hints.flags & c.PAspect != 0 and hints.min_aspect.x > 0) limits.ratio = .{
            .min = .{ .w = hints.min_aspect.x, .h = hints.min_aspect.y },
            .max = .{ .w = hints.max_aspect.x, .h = hints.max_aspect.y },
        };
        if (!window.flags.maximized.any()) {
            limits.step = .{ .w = hints.width_inc, .h = hints.height_inc };
            limits.base = .{ .w = hints.base_width, .h = hints.base_height };
        }
    }
    const size = windowsize.constrain(.{ .w = @as(c_int, @bitCast(width.*)), .h = @as(c_int, @bitCast(height.*)) }, limits);
    if (size.w > 0) width.* = @intCast(@min(size.w, std.math.maxInt(c_int)));
    if (size.h > 0) height.* = @intCast(@min(size.h, std.math.maxInt(c_int)));
}

/// Not larger than this, and as many steps as the program wants.
pub fn wWindowCropSize(window: *const Window, max_width: c_uint, max_height: c_uint, width: *c_uint, height: *c_uint) void {
    const hints = window.normal_hints;
    width.* = windowsize.crop(
        width.*,
        max_width,
        if (hints) |known| @bitCast(known.base_width) else 0,
        if (hints) |known| @bitCast(known.width_inc) else 1,
    );
    height.* = windowsize.crop(
        height.*,
        max_height,
        if (hints) |known| @bitCast(known.base_height) else 0,
        if (hints) |known| @bitCast(known.height_inc) else 1,
    );
}

/// The place is that of the frame, the size is that of the program. wWindowConstrainSize()
/// has to check the size before.
pub fn wWindowConfigure(window: *Window, wanted_x: c_int, wanted_y: c_int, wanted_width: c_int, wanted_height: c_int) void {
    const frame = window.frame.?;
    const core = frame.core;
    var x = wanted_x;
    var y = wanted_y;
    const resizes = wanted_width != @as(c_int, @bitCast(window.client.width)) or wanted_height != @as(c_int, @bitCast(window.client.height));
    if (hasAttribute(window, "dont_move_off")) _ = screens.wScreenBringInside(window.screen_ptr, &x, &y, wanted_width, wanted_height);

    if (resizes) {
        const width: c_int = @max(wanted_width, c.MIN_WINDOW_SIZE);
        const height: c_int = @max(wanted_height, c.MIN_WINDOW_SIZE);
        // The larger one first, or the frame could be seen behind the program
        if (height > core.height or width > core.width) x11_client.wClientResize(window, width, height);
        if (window.flags.shaded) {
            framewin.wFrameWindowConfigure(frame, x, y, width, core.height);
            window.old_geometry.height = @bitCast(height);
        } else {
            framewin.wFrameWindowConfigure(frame, x, y, width, height +% frame.top_width +% frame.bottom_width);
        }
        // With another gravity, X has moved it inside of the frame
        if (window.normal_hints != null and window.normal_hints.?.win_gravity != c.NorthWestGravity) {
            x11_client.wClientMove(window, 0, frame.top_width);
        }
        if (height <= core.height and width <= core.width) x11_client.wClientResize(window, width, height);
        window.client.width = @bitCast(width);
        window.client.height = @bitCast(height);
    } else if (x != window.frame_x or y != window.frame_y) {
        cores.wCoreMove(core, x, y);
    }
    setPlace(window, x, y);

    if (resizes and window.flags.shaped and global.xext.shape.supported) x11_client.wWindowSetShape(window);
    if (resizes) shadows.passClicks(window) else x11_client.wWindowSynthConfigureNotify(window);
    windowhints.wNETFrameExtents(window);
    workspacesets.followPlace(window);
    reserved.moved(window);
    events.wSendRequests();
}

fn setPlace(window: *Window, x: c_int, y: c_int) void {
    const border = if (common.hasBorder(window)) window.screen_ptr.frame_border_width else 0;
    window.frame_x = x;
    window.frame_y = y;
    window.client.x = x +% border;
    window.client.y = y +% window.frame.?.top_width +% border;
}

/// The program does not hear of it. That is for the end of a move, with
/// wWindowSynthConfigureNotify().
pub fn wWindowMove(window: *Window, wanted_x: c_int, wanted_y: c_int) void {
    const core = window.frame.?.core;
    var x = wanted_x;
    var y = wanted_y;
    if (hasAttribute(window, "dont_move_off")) _ = screens.wScreenBringInside(window.screen_ptr, &x, &y, core.width, core.height);
    cores.wCoreMove(core, x, y);
    setPlace(window, x, y);
    workspacesets.followPlace(window);
    reserved.moved(window);
}

/// Moves it unless it is completely on one monitor.
pub fn bringInside(window: *Window) void {
    const border: i64 = if (common.hasBorder(window)) window.screen_ptr.frame_border_width else 0;
    const seen = shadows.visiblePart(window);
    const rect: Rect = .{ .x = seen.x - border, .y = seen.y - border, .w = seen.w + 2 * border, .h = seen.h + 2 * border };
    for (xinerama.known(window.screen_ptr)) |head| if (contains(heads.rectOf(head), rect)) return;
    wWindowSnapToHead(window);
}

fn contains(outer: Rect, inner: Rect) bool {
    return inner.x >= outer.x and inner.y >= outer.y and
        inner.x + inner.w <= outer.x + outer.w and inner.y + inner.h <= outer.y + outer.h;
}

/// Its monitor may be gone.
pub fn wWindowSnapToHead(window: *Window) void {
    const core: *const cores.Core = window.frame.?.core;
    const border = if (common.hasBorder(window)) window.screen_ptr.frame_border_width else 0;
    const shadow = shadows.of(window);
    var x = window.frame_x -% border +% shadow.left;
    var y = window.frame_y -% border +% shadow.top;
    if (screens.wScreenBringInside(window.screen_ptr, &x, &y, core.width +% 2 * border -% shadow.width(), core.height +% 2 * border -% shadow.height())) {
        wWindowMove(window, x +% border -% shadow.left, y +% border -% shadow.top);
    }
}

// Its workspace

pub fn wWindowChangeWorkspace(window: *Window, workspace: c_int) void {
    const screen: *screens.Screen = window.screen_ptr;
    const frame = window.frame.?;
    const flags = &window.flags;
    if (workspace >= screen.workspaceCount() or workspace < 0 or workspace == frame.workspace) return;
    if (!isOmnipresent(window) and workspaces.at(screen, workspace).set != workspaces.at(screen, frame.workspace).set) {
        const was_visible = workspaces.isOnVisible(window);
        frame.workspace = @truncate(workspace);
        // One that comes from a hidden workspace has to be shown at its new place
        if (was_visible or workspaces.isVisible(screen, workspace)) workspacesets.followWorkspace(window);
    }

    var disappears = false;
    const icon_changes = flags.miniaturized and !preferences.sticky_icons;
    if (workspaces.isVisible(screen, workspace)) {
        if (icon_changes) {
            showIcon(window, true);
        } else if (!flags.mapped and !flags.miniaturized and !flags.hidden) {
            wWindowMap(window);
        }
    } else if ((flags.mapped or flags.shaded or icon_changes) and !isOmnipresent(window) and !flags.changing_workspace) {
        const application: ?*applications.Application = objects.wApplicationOf(window.main_window);
        if (application) |known| known.last_workspace = workspace;
        if (flags.miniaturized) {
            showIcon(window, false);
        } else {
            disappears = true;
            if (flags.focused) focus.wSetFocusTo(screen, null);
        }
    }
    if (!isOmnipresent(window)) {
        frame.workspace = @truncate(workspace);
        notifications.changed_workspace.tell(window);
    }
    if (disappears) wWindowUnmap(window);
}

fn showIcon(window: *const Window, there: bool) void {
    const icon: *icons.Icon = window.icon orelse return;
    if (there) cores.wCoreMap(icon.core) else cores.wCoreUnmap(icon.core);
    icon.mapped = there;
}

/// Counted from the current one.
pub fn wWindowChangeWorkspaceRelative(window: *Window, amount: c_int) void {
    const number = workspaces.further(window.screen_ptr, workspaces.near(window), amount) orelse return;
    wWindowChangeWorkspace(window, number);
}
