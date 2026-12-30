//! What the programs ask for their windows: the size and the place, and the properties
//! that they change. See x11/client.zig for what we do with the windows.

const std = @import("std");
const common = @import("common.zig");
const notifications = @import("notifications.zig");
const windowhints = @import("windowhints.zig");
const colormap = @import("x11/colormap.zig");
const appmenu = @import("appmenu.zig");
const arrange = @import("arrange.zig");
const cores = @import("x11/window.zig");
const directions = @import("directions.zig");
const focus = @import("focus.zig");
const iconpaint = @import("iconpaint.zig");
const icons = @import("icon.zig");
const names = @import("names.zig");
const objects = @import("x11/objects.zig");
const properties = @import("x11/properties.zig");
const stacking = @import("stacking.zig");
const superfluous = @import("superfluous.zig");
const x11_client = @import("x11/client.zig");
const applications = @import("application.zig");
const attributes_zig = @import("attributes.zig");
const framewin = @import("framewin.zig");
const global = @import("global.zig");
const gnustep = @import("gnustep.zig");
const preferences = @import("preferences.zig");
const windowframe = @import("windowframe.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const appicons = @import("appicon.zig");
const leaders = @import("leaders.zig");
const screens = @import("screen.zig");
const c = common.c;
const gpa = common.gpa;
const hasAttribute = common.hasAttribute;
const Window = windows.Window;

/// WM_STATE: withdrawn, normal or iconic.
pub fn wClientSetState(window: *Window, state: c_int, icon: c.Window) void {
    window.state = state;
    const numbers = [2]c_long{ state, @bitCast(icon) };
    properties.wSetNumbers(window.client_win, global.atom.wm.state, global.atom.wm.state, &numbers, numbers.len);
}

/// The corner or edge that stays where it is when the frame comes around the window:
/// -1 for the left or upper one, 1 for the right or lower one, 0 for the middle.
pub fn wClientGetGravityOffsets(window: *const Window, x: *c_int, y: *c_int) void {
    x.*, y.* = switch (window.normal_hints.*.win_gravity) {
        c.ForgetGravity, c.CenterGravity, c.StaticGravity => .{ 0, 0 },
        c.NorthGravity => .{ 0, -1 },
        c.NorthEastGravity => .{ 1, -1 },
        c.WestGravity => .{ -1, 0 },
        c.EastGravity => .{ 1, 0 },
        c.SouthWestGravity => .{ -1, 1 },
        c.SouthGravity => .{ 0, 1 },
        c.SouthEastGravity => .{ 1, 1 },
        // NorthWestGravity, or no such thing
        else => .{ -1, -1 },
    };
}

/// The program wants another size, place or position in the stack.
pub fn wClientConfigure(maybe: ?*Window, request: *const x11_client.ConfigureRequest) void {
    const window = maybe orelse return x11_client.wConfigureUnmanaged(request);
    window.flags.shaped = x11_client.wClientIsShaped(window.client_win) != 0;
    if (request.value_mask & c.CWStackMode != 0) restack(window, request);
    if (request.value_mask & c.CWBorderWidth != 0) window.old_border_width = @truncate(request.border_width);
    // The height would be wrong
    if (window.flags.shaded) return;
    if (request.value_mask & (c.CWX | c.CWY | c.CWWidth | c.CWHeight) != 0) moveAndResize(window, request);
}

fn restack(window: *Window, request: *const x11_client.ConfigureRequest) void {
    var above = request.above;
    if (request.value_mask & c.CWSibling != 0) {
        if (@as(?*objects.Object, objects.wObjectOf(above))) |object| if (object.parent_type == .window) {
            const sibling: *Window = @ptrCast(@alignCast(object.parent));
            above = sibling.frame.?.core.window;
        };
    }
    cores.wCoreStack(window.frame.?.core, @intCast(request.value_mask & (c.CWSibling | c.CWStackMode)), above, request.detail);
    // Levels and transients matter more than what the program wants
    stacking.RemakeStackList(window.screen_ptr);
}

/// The states of a window that end when its width changes, or its height.
const maximized_width: u16 = directions.horizontal | directions.top | directions.bottom | directions.maximus | directions.central;
const maximized_height: u16 = directions.vertical | directions.left | directions.right | directions.maximus | directions.central;

/// Those in which it does not have its own width or height.
const other_width: u16 = directions.horizontal | directions.left | directions.right | directions.maximus | directions.central;
const other_height: u16 = directions.vertical | directions.top | directions.bottom | directions.maximus | directions.central;

/// Some programs, like VirtualBox, correct the place of their windows by a pixel or two
/// again and again. That is ignored.
const smallest_move = 3;

fn moveAndResize(window: *Window, request: *const x11_client.ConfigureRequest) void {
    const frame: *const framewin.Frame = window.frame.?;
    const mask = request.value_mask;
    var x = if (mask & c.CWX != 0) request.x else window.frame_x;
    var y = if (mask & c.CWY != 0) request.y -% heightAbove(window) else window.frame_y;
    var width: c_uint = @bitCast(if (mask & c.CWWidth != 0) request.width else frame.core.width);
    var height: c_uint = @bitCast(if (mask & c.CWHeight != 0) request.height else frame.core.height -% frame.top_width -% frame.bottom_width);

    if (window.flags.mapped and window.moveresize.active == 0 and mask & (c.CWX | c.CWY) != 0 and
        @abs(x -% window.frame_x) < smallest_move and @abs(y -% window.frame_y) < smallest_move)
    {
        x = window.frame_x;
        y = window.frame_y;
    }

    const maximized = window.flags.maximized;
    if (x != window.frame_x or width != window.client.width) window.flags.maximized &= ~maximized_width;
    if (y != window.frame_y or height != window.client.height) window.flags.maximized &= ~maximized_height;

    windowplace.wWindowConstrainSize(window, &width, &height);
    windowplace.wWindowConfigure(window, x, y, @bitCast(width), @bitCast(height));

    // While it is maximized, this is the place where it goes back to
    if (window.flags.maximized & other_width == 0) {
        window.old_geometry.x = x;
        window.old_geometry.width = width;
    }
    if (window.flags.maximized & other_height == 0) {
        window.old_geometry.y = y;
        window.old_geometry.height = height;
    }
    if (window.flags.maximized != maximized) notifications.changed_state.tell(.{ .window = window });
}

/// How much of the frame is above the place that the program means. With gravity to the
/// south, the lower edges are in the same place, see wManageWindow().
fn heightAbove(window: *const Window) c_int {
    const frame: *const framewin.Frame = window.frame.?;
    var x: c_int = undefined;
    var y: c_int = undefined;
    wClientGetGravityOffsets(window, &x, &y);
    if (y < 0) return 0;
    return if (y > 0) frame.top_width +% frame.bottom_width else frame.top_width;
}

/// A property has changed. The window can also be the description of the main window of a
/// program. That one has no frame.
pub fn wClientCheckProperty(window: *Window, property: c.Atom) void {
    const atoms = &global.atom;
    switch (property) {
        c.XA_WM_NAME => nameChanged(window),
        c.XA_WM_ICON_NAME => if (window.icon) |icon| {
            icons.wIconChangeTitle(icon, window);
            iconpaint.wIconPaint(icon);
        },
        c.XA_WM_COMMAND => commandChanged(window),
        c.XA_WM_HINTS => hintsChanged(window),
        c.XA_WM_NORMAL_HINTS => {
            var info: x11_client.Info = undefined;
            if (x11_client.wGetWindowInfo(window.client_win, &info) != 0) readNormalHints(window, null);
        },
        c.XA_WM_TRANSIENT_FOR => ownerChanged(window),
        else => if (property == atoms.wm.protocols) {
            properties.PropGetProtocols(window.client_win, &window.protocols);
            window.client_flags.kill_close = !window.protocols.DELETE_WINDOW;
            if (window.frame != null) windowframe.wWindowUpdateButtonImages(window);
        } else if (property == atoms.wm.colormap_windows) {
            GetColormapWindows(window);
            colormap.wColormapInstallForWindow(window.screen_ptr, window);
        } else if (property == atoms.wmaker.menu) {
            menuChanged(window);
        } else if (property == atoms.gnustep.wm_attr) {
            var attributes: [*c]gnustep.Attributes = undefined;
            if (properties.PropGetGNUstepWMAttr(window.client_win, &attributes) != 0) {
                defer c.free(attributes);
                attributes_zig.wWindowUpdateGNUstepAttr(window, attributes);
            }
        } else windowhints.changed(window, property),
    }
}

fn nameChanged(window: *Window) void {
    // It has a better one
    if (window.flags.net_has_title) return;
    const name = properties.wGetName(window.client_win);
    defer if (name != null) common.free(name);
    windowframe.wWindowUpdateName(window, name);
}

/// The icon of the program knows how to start it.
fn commandChanged(window: *const Window) void {
    if (window.main_window == c.None) return;
    const application: *applications.Application = objects.wApplicationOf(window.main_window) orelse return;
    const icon: *appicons.AppIcon = application.app_icon orelse return;
    if (icon.docked) return;
    const command = names.GetCommandForWindow(window.main_window);
    if (command == null) return;
    if (icon.command != null) common.free(icon.command);
    icon.command = command;
}

fn hintsChanged(window: *Window) void {
    const hints: ?*c.XWMHints = properties.wGetHints(window.client_win);
    const old_group = groupOf(window.wm_hints);
    if (window.wm_hints != null) common.free(window.wm_hints);
    window.wm_hints = hints;

    // A shared icon stays shared. And the description of a program belongs to it, whatever
    // its main window says, and goes away with it
    if (window.fake_group == null and window.frame != null) groupChanged(window, old_group, groupOf(hints));

    if (hints) |new| {
        if (new.flags & (c.IconPixmapHint | c.IconWindowHint) != 0 and !hasAttribute(window, "always_user_icon")) updateIcons(window);
    } else window.group_id = c.None;
    window.flags.urgent = if (hints) |new| new.flags & c.XUrgencyHint != 0 else false;
    superfluous.wAppBounceWhileUrgent(objects.wApplicationOf(window.main_window));
}

fn groupOf(maybe: ?*const c.XWMHints) c.Window {
    const hints = maybe orelse return c.None;
    return if (hints.flags & c.WindowGroupHint != 0) hints.window_group else c.None;
}

/// The window now belongs to another program. The group counts more than the client leader.
fn groupChanged(window: *Window, old: c.Window, new: c.Window) void {
    if (old == new) return;
    if (old != c.None or window.client_leader != c.None) applications.wApplicationDestroy(objects.wApplicationOf(window.main_window));
    window.main_window = if (new != c.None) new else window.client_leader;
    window.group_id = new;
    if (window.main_window != c.None) _ = applications.wApplicationCreate(window);
}

fn updateIcons(window: *const Window) void {
    if (window.flags.miniaturized) if (window.icon) |icon| icons.wIconUpdate(icon);
    const application: *const applications.Application = objects.wApplicationOf(window.main_window) orelse return;
    if (application.app_icon) |icon| icons.wIconUpdate(icon.*.icon);
}

/// WM_TRANSIENT_FOR has changed: whether this is a dialog, and of which window.
fn ownerChanged(window: *Window) void {
    var new: c.Window = undefined;
    if (properties.wGetTransientFor(window.client_win, &new) == 0) {
        new = c.None;
    } else if (new == c.None or new == window.client_win) {
        // Of all windows of the program
        new = window.screen_ptr.*.root_win;
    }
    if (new == window.transient_for) return;

    // The title bar of the owner only shows it while the window has the focus. Otherwise
    // it may show it for another dialog
    if (window.flags.focused) {
        if (windows.wWindowFor(window.transient_for)) |owner| if (owner.flags.semi_focused) {
            owner.flags.semi_focused = false;
            showFocus(owner, framewin.look.unfocused);
        };
        if (windows.wWindowFor(new)) |owner| if (!owner.flags.semi_focused) {
            owner.flags.semi_focused = true;
            showFocus(owner, framewin.look.semi_focused);
        };
    }
    window.transient_for = new;

    // Dialogs are miniaturized together with their owner
    const is_dialog = new != c.None;
    if (hasAttribute(window, "no_miniaturizable") == is_dialog) return;
    window.client_flags.no_miniaturizable = is_dialog;
    window.client_flags.no_miniaturize_button = is_dialog;
    if (window.frame != null) windowframe.wWindowConfigureBorders(window);
}

/// GNUstep draws its title bars itself.
fn showFocus(window: *const Window, state: c_int) void {
    if (window.flags.is_gnustep) return;
    if (window.frame) |frame| framewin.wFrameWindowChangeState(frame, state);
}

/// The menu that the program supplies.
fn menuChanged(window: *Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    const application: *applications.Application = objects.wApplicationOf(window.main_window) orelse return;
    if (application.menu) |menu| {
        appmenu.wAppMenuDestroy(menu);
        application.menu = null;
    }
    if (window.fake_group) |group| {
        applications.wApplicationDestroy(application);
        endGroup(screen, group);
        if (objects.wApplicationOf(window.main_window)) |new| new.menu = appmenu.wAppMenuGet(screen, window.main_window);
        if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(screen, c.True);
    } else application.menu = appmenu.wAppMenuGet(screen, window.main_window);

    // So that the menu appears
    focus.wSetFocusTo(screen, null);
    focus.wSetFocusTo(screen, screen.focused_window);
}

/// The windows that shared an icon get their own: a program with a menu cannot share one.
fn endGroup(screen: *screens.Screen, group: *leaders.Group) void {
    var next: ?*Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (window.fake_group != group) continue;
        window.client_flags.shared_appicon = false;
        window.fake_group = null;
        window.main_window = if (window.group_id != c.None)
            window.group_id
        else if (window.client_leader != c.None)
            window.client_leader
        else if (hasAttribute(window, "emulate_appicon"))
            window.client_win
        else
            c.None;
        if (window.main_window != c.None) _ = applications.wApplicationCreate(window);
    }
    if (group.leader != c.None) x11_client.wDestroyFakeLeader(group.leader);
    group.retainCount = 0;
    group.leader = c.None;
    group.origLeader = c.None;
}

const Place = struct { x: *c_int, y: *c_int, width: *c_uint, height: *c_uint };

/// Reads which sizes the program allows, and corrects what makes no sense. Also tells the
/// place and size of the window. If `geometry` is True, old programs may have asked for
/// others in these hints.
pub fn wClientGetNormalHints(
    window: *Window,
    info: *const x11_client.Info,
    geometry: c.Bool,
    x: *c_int,
    y: *c_int,
    width: *c_uint,
    height: *c_uint,
) void {
    x.* = info.x;
    y.* = info.y;
    width.* = @bitCast(info.width);
    height.* = @bitCast(info.height);
    readNormalHints(window, if (geometry != 0) .{ .x = x, .y = y, .width = width, .height = height } else null);
}

fn readNormalHints(window: *Window, wanted: ?Place) void {
    if (window.normal_hints == null) {
        const new = gpa.create(c.XSizeHints) catch common.oom();
        new.* = std.mem.zeroes(c.XSizeHints);
        window.normal_hints = new;
    }
    const hints: *c.XSizeHints = window.normal_hints;
    const screen: *const screens.Screen = window.screen_ptr;
    var old: c_int = 0;
    if (properties.PropGetNormalHints(window.client_win, hints, &old) == 0) hints.flags = 0;
    const flags = hints.flags;

    if (flags & c.PWinGravity == 0) hints.win_gravity = c.NorthWestGravity;
    if (flags & c.PBaseSize == 0) {
        hints.base_width = 0;
        hints.base_height = 0;
    }
    if (flags & c.PMinSize == 0 or hints.min_width <= 0) hints.min_width = c.MIN_WINDOW_SIZE;
    if (flags & c.PMinSize == 0 or hints.min_height <= 0) hints.min_height = c.MIN_WINDOW_SIZE;
    if (flags & c.PMaxSize == 0) {
        hints.max_width = screen.scr_width * 2;
        hints.max_height = screen.scr_height * 2;
    }
    hints.max_width = @max(hints.max_width, hints.min_width);
    hints.max_height = @max(hints.max_height, hints.min_height);
    if (flags & c.PResizeInc == 0 or hints.width_inc <= 0) hints.width_inc = 1;
    if (flags & c.PResizeInc == 0 or hints.height_inc <= 0) hints.height_inc = 1;
    if (flags & c.PAspect != 0) {
        hints.min_aspect.x = @max(1, hints.min_aspect.x);
        hints.min_aspect.y = @max(1, hints.min_aspect.y);
        hints.max_aspect.x = @max(1, hints.max_aspect.x);
        hints.max_aspect.y = @max(1, hints.max_aspect.y);
    }

    const place = wanted orelse return;
    if (old == 0 or screen.flags.startup) return;
    if (flags & (c.USPosition | c.PPosition) != 0) {
        place.x.* = hints.x;
        place.y.* = hints.y;
    }
    if (flags & (c.USSize | c.PSize) != 0) {
        place.width.* = @bitCast(hints.width);
        place.height.* = @bitCast(hints.height);
    }
}

/// The windows that have their own colors.
pub fn GetColormapWindows(window: *Window) void {
    if (window.cmap_windows != null) common.free(window.cmap_windows);
    window.cmap_window_no = 0;
    window.cmap_windows = @ptrCast(properties.wGetNumbers(
        window.client_win,
        global.atom.wm.colormap_windows,
        c.XA_WINDOW,
        0,
        &window.cmap_window_no,
    ));
}
