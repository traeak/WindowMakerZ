//! Hides all windows of an application at once, or shows them again.

const std = @import("std");
const common = @import("common.zig");
const focus = @import("focus.zig");
const inspector = @import("inspector.zig");
const miniaturize = @import("miniaturize.zig");
const notifications = @import("notifications.zig");
const placement = @import("placement.zig");
const stacking = @import("stacking.zig");
const zoom = @import("zoom.zig");
const client = @import("client.zig");
const shade = @import("shade.zig");
const x11_client = @import("x11/client.zig");
const arrange = @import("arrange.zig");
const cores = @import("x11/window.zig");
const iconpaint = @import("iconpaint.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const window_zig = @import("window.zig");
const windowplace = @import("windowplace.zig");
const xinerama = @import("xinerama.zig");
const applications = @import("application.zig");
const screens = @import("screen.zig");
const appicons = @import("appicon.zig");
const icons = @import("icon.zig");
const menus = @import("menu.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const hasAttribute = common.hasAttribute;
const Window = window_zig.Window;
const Application = applications.Application;

fn changed(window: *Window) void {
    notifications.changed_state.tell(.{ .window = window });
}

fn rectOf(core: *const cores.Core, x: c_int, y: c_int) zoom.Rect {
    return .{ .x = x, .y = y, .width = core.width, .height = core.height };
}

fn isAnimated(window: *const Window) bool {
    return @hasDecl(c, "USE_ANIMATIONS") and !window.screen_ptr.*.flags.startup and preferences.no_animations == 0;
}

fn isThere(screen: *const screens.Screen, window: *const Window) bool {
    return window_zig.wWindowIsThere(screen, window) != 0;
}

/// The one that lost the focus first.
fn lastOf(screen: *const screens.Screen) ?*Window {
    var last: *Window = screen.focused_window orelse return null;
    while (last.prev != null) last = last.prev;
    return last;
}

fn hideWindow(window: *Window, app_icon: *const appicons.AppIcon, animate: bool) void {
    if (window.flags.miniaturized) {
        if (window.icon != null) {
            cores.wCoreUnmap(window.icon.*.core);
            window.icon.*.mapped = false;
        }
        window.flags.hidden = true;
        return changed(window);
    }

    if (window.flags.inspector_open) inspector.wHideInspectorForWindow(window);
    window.flags.hidden = true;
    windowplace.wWindowUnmap(window);
    client.wClientSetState(window, c.IconicState, app_icon.icon.*.icon_win);
    miniaturize.repaint();
    if (animate and isAnimated(window) and !window.flags.skip_next_animation) {
        zoom.animate(
            window.screen_ptr,
            rectOf(window.frame.*.core, window.frame_x, window.frame_y),
            rectOf(app_icon.icon.*.core, app_icon.x_pos, app_icon.y_pos),
        );
    }
    window.flags.skip_next_animation = false;
    changed(window);
}

/// For a hidden window that does not belong to an application anymore.
pub fn showWindow(window: *Window) void {
    showFrom(window, null);
}

/// With an animation if there is an icon.
fn showFrom(window: *Window, maybe: ?*const appicons.AppIcon) void {
    const screen: *screens.Screen = window.screen_ptr;
    window.flags.hidden = false;
    // Its monitor may be gone
    windowplace.wWindowSnapToHead(window);

    const core = window.frame.*.core;
    if (maybe) |app_icon| if (isAnimated(window)) {
        zoom.animate(
            screen,
            rectOf(app_icon.icon.*.core, app_icon.x_pos, app_icon.y_pos),
            rectOf(core, window.frame_x, window.frame_y),
        );
    };
    window.flags.skip_next_animation = false;
    if (screen.current_workspace == window.frame.*.workspace) {
        x11_client.wClientMap(window);
        cores.wCoreMap(core);
        client.wClientSetState(window, c.NormalState, c.None);
        window.flags.mapped = true;
        stacking.wRaiseFrame(core);
    }
    if (window.flags.inspector_open) inspector.wUnhideInspectorForWindow(window);
    changed(window);
}

pub fn wHideApplication(maybe: ?*Application) void {
    const application = maybe orelse return common.warning(@src(), "trying to hide a non grouped window", .{});
    const leader: *Window = application.main_window_desc orelse
        return common.warning(@src(), "group leader not found for window group", .{});
    const screen: *screens.Screen = leader.screen_ptr;
    const focused: *Window = screen.focused_window orelse return;

    application.last_focused = if (focused.main_window == application.main_window) focused else null;
    var animate = !application.flags.skip_next_animation;
    var had_focus = false;
    var next: ?*Window = focused;
    while (next) |window| : (next = window.prev) {
        if (window.main_window != application.main_window) continue;
        if (window.flags.focused) had_focus = true;
        if (@as(?*appicons.AppIcon, application.app_icon)) |app_icon| {
            hideWindow(window, app_icon, animate);
            animate = false;
        }
    }
    application.flags.skip_next_animation = false;

    if (had_focus) focus.wSetFocusTo(screen, if (preferences.focus_mode == preferences.focus.click) firstVisible(screen) else null);
    application.flags.hidden = true;
    if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(screen, c.True);
    paintIcon(application);
}

fn firstVisible(screen: *const screens.Screen) ?*Window {
    var next: ?*Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (hasAttribute(window, "no_focusable") or window.flags.hidden) continue;
        if (window.flags.mapped or window.flags.shaded) return window;
    }
    return null;
}

/// It shows whether the application is hidden.
fn paintIcon(application: *const Application) void {
    if (!@hasDecl(c, "HIDDENDOT")) return;
    if (application.app_icon != null) iconpaint.wIconPaint(application.app_icon.*.icon);
}

/// With `all` those that are miniaturized or shaded too. That handles other events, and the
/// application may be gone then.
pub fn wUnhideApplication(maybe: ?*Application, all: c.Bool, bring_here: c.Bool) void {
    const application = maybe orelse return;
    const leader = application.main_window;
    const screen: *screens.Screen = application.main_window_desc.*.screen_ptr;
    const is_here = bring_here != 0;

    var focused: ?*Window = null;
    var animate = !application.flags.skip_next_animation;
    var next = lastOf(screen) orelse return;
    while (true) {
        const window = next;
        // The order may change
        var following: ?*Window = window.next;
        if (window.main_window == application.main_window) {
            if (window.flags.focused or focused == null or !focused.?.flags.focused) focused = window;

            if (window.flags.miniaturized) {
                showIcon(screen, window, is_here);
                if (is_here) windowplace.wWindowChangeWorkspace(window, screen.current_workspace);
                window.flags.hidden = false;
                if (all != 0 and window.frame.*.workspace == screen.current_workspace) {
                    miniaturize.wDeiconifyWindow(window);
                    // Any of them may be gone
                    if (objects.wApplicationOf(leader) != application) return;
                    if (focused) |known| if (!isThere(screen, known)) {
                        focused = null;
                    };
                    if (following) |known| if (!isThere(screen, known)) {
                        following = lastOf(screen);
                    };
                }
                if (isThere(screen, window)) changed(window);
            } else if (window.flags.shaded) {
                if (is_here) windowplace.wWindowChangeWorkspace(window, screen.current_workspace);
                window.flags.hidden = false;
                stacking.wRaiseFrame(window.frame.*.core);
                if (window.frame.*.workspace == screen.current_workspace) {
                    cores.wCoreMap(window.frame.*.core);
                    if (all != 0) shade.wUnshadeWindow(window);
                }
                changed(window);
            } else if (window.flags.hidden) {
                if (is_here) windowplace.wWindowChangeWorkspace(window, screen.current_workspace);
                showFrom(window, if (animate) application.app_icon else null);
                animate = false;
            } else {
                if (is_here and window.frame.*.workspace != screen.current_workspace) {
                    windowplace.wWindowChangeWorkspace(window, screen.current_workspace);
                }
                stacking.wRaiseFrame(window.frame.*.core);
            }
        }
        next = following orelse break;
    }
    application.flags.skip_next_animation = false;
    application.flags.hidden = false;

    // It may have been closed since the application was hidden
    const last: ?*Window = application.last_focused;
    if (last != null and isThere(screen, last.?) and last.?.main_window == leader and last.?.flags.mapped) {
        stacking.wRaiseFrame(last.?.frame.*.core);
        focus.wSetFocusTo(screen, last);
    } else if (focused != null) focus.wSetFocusTo(screen, focused);
    application.last_focused = null;
    if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(screen, c.True);
    paintIcon(application);
}

/// That of a miniaturized window, if one can see it on this workspace.
fn showIcon(screen: *screens.Screen, window: *Window, is_here: bool) void {
    if (!is_here and preferences.sticky_icons == 0 and window.frame.*.workspace != screen.current_workspace) return;
    const icon: *icons.Icon = window.icon orelse return;
    if (!icon.mapped) {
        var x: c_int = undefined;
        var y: c_int = undefined;
        placement.PlaceIcon(screen, &x, &y, xinerama.wGetHeadForWindow(window));
        if (window.icon_x != x or window.icon_y != y) cores.wCoreMove(icon.core, x, y);
        window.icon_x = x;
        window.icon_y = y;
        cores.wCoreMap(icon.core);
        icon.mapped = true;
    }
    stacking.wRaiseFrame(icon.core);
}

fn canBeHidden(screen: *const screens.Screen, window: *const Window) bool {
    return window.frame.*.workspace == screen.current_workspace and !window.flags.miniaturized and
        !window.flags.hidden and !window.flags.internal_window;
}

fn miniaturizeAtOnce(window: *Window) void {
    if (hasAttribute(window, "no_miniaturizable")) return;
    window.flags.skip_next_animation = true;
    miniaturize.wIconifyWindow(window);
}

/// Miniaturizes all windows of the workspace.
pub fn miniaturizeAll(screen: *screens.Screen) void {
    // First only a list of them, as the order changes meanwhile
    var windows: std.ArrayList(*Window) = .empty;
    defer windows.deinit(gpa);
    if (@as(?*menus.Menu, screen.switch_menu)) |menu| {
        for (0..cast(usize, menu.entry_no)) |i| {
            windows.append(gpa, @ptrCast(@alignCast(menu.entries[i].*.clientdata))) catch common.oom();
        }
    } else {
        var next: ?*Window = screen.focused_window;
        while (next) |window| : (next = window.prev) windows.append(gpa, window) catch common.oom();
    }
    // Other events are handled in between, so some can be gone
    for (windows.items) |window| if (isThere(screen, window) and canBeHidden(screen, window)) miniaturizeAtOnce(window);
}

/// Hides the applications of the other windows, and miniaturizes windows without one.
pub fn wHideOtherApplications(maybe: ?*Window) void {
    const stays = maybe orelse return;
    const screen: *screens.Screen = stays.screen_ptr;
    var next: ?*Window = screen.focused_window;
    while (next) |window| {
        if (window != stays and canBeHidden(screen, window) and
            inspector.wGetWindowOfInspectorForWindow(window) != stays and !hasAttribute(window, "no_hide_others"))
        {
            hideOther(window, stays);
            // Other events are handled meanwhile, so windows can be gone
            if (!isThere(screen, stays)) return;
            if (!isThere(screen, window)) {
                next = screen.focused_window;
                continue;
            }
        }
        next = window.prev;
    }
}

fn hideOther(window: *Window, stays: *const Window) void {
    if (window.main_window == c.None or hasAttribute(window, "no_appicon")) return miniaturizeAtOnce(window);
    if (window.main_window == stays.main_window) return;
    const application: *Application = objects.wApplicationOf(window.main_window) orelse return miniaturizeAtOnce(window);
    application.flags.skip_next_animation = true;
    wHideApplication(application);
}

/// Those of the workspace, also if they are miniaturized.
pub fn showAll(screen: *screens.Screen) void {
    const focused: ?*Window = screen.focused_window;
    var next = focused;
    while (next) |window| {
        if (!window.flags.internal_window and
            (window.frame.*.workspace == screen.current_workspace or common.isOmnipresent(window))) show(window);
        // Other events are handled meanwhile, so windows can be gone
        next = if (isThere(screen, window)) window.prev else screen.focused_window;
    }
    if (focused == null or isThere(screen, focused.?)) focus.wSetFocusTo(screen, focused);
}

fn show(window: *Window) void {
    if (window.flags.hidden and !window.flags.miniaturized) {
        if (objects.wApplicationOf(window.main_window)) |application| {
            return wUnhideApplication(application, c.False, c.False);
        }
    } else if (!window.flags.miniaturized) return;
    window.flags.skip_next_animation = true;
    miniaturize.wDeiconifyWindow(window);
}
