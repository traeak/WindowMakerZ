//! When a window appears: what is known about it, where it goes, and its frame.

const std = @import("std");
const common = @import("common.zig");
const attention = @import("attention.zig");
const notifications = @import("notifications.zig");
const windowlist = @import("windowlist.zig");
const c = common.c;
const hasAttribute = common.hasAttribute;
const isOmnipresent = common.isOmnipresent;
const attributes = @import("attributes.zig");
const client_zig = @import("client.zig");
const colormap = @import("x11/colormap.zig");
const cores = @import("x11/window.zig");
const focus = @import("focus.zig");
const hide = @import("hide.zig");
const input = @import("x11/input.zig");
const leaders = @import("leaders.zig");
const objects = @import("x11/objects.zig");
const placement = @import("placement.zig");
const properties = @import("x11/properties.zig");
const savedstates = @import("savedstates.zig");
const stacking = @import("stacking.zig");
const superfluous = @import("superfluous.zig");
const windowframe = @import("windowframe.zig");
const windowhints = @import("windowhints.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const workspacesets = @import("workspacesets.zig");
const windowtypes = @import("windowtypes.zig");
const x11_client = @import("x11/client.zig");
const xinerama = @import("xinerama.zig");
const applications = @import("application.zig");
const framewin = @import("framewin.zig");
const geometry = @import("geometry.zig");
const global = @import("global.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const unmanage = @import("unmanage.zig");
const wdefaults = @import("wdefaults.zig");
const windowlevels = @import("windowlevels.zig");
const windowplace = @import("windowplace.zig");

const Window = windows.Window;

/// A window of a program. Null if nobody should manage it, or if it is gone already.
pub fn wManageWindow(screen: *screens.Screen, id: c.Window) ?*Window {
    input.wGrabServer();
    properties.wAskForProperties(id);
    const found = x11_client.wGetWindowInfo(id);
    if (found == null or found.?.unmanaged) {
        input.wUngrabServer();
        return null;
    }
    const info = found.?;
    const old_state = properties.PropGetWindowState(id);
    // At the start, only those that somebody can see or that were managed before
    if (screen.flags.startup and old_state < 0 and !info.mapped) {
        input.wUngrabServer();
        return null;
    }

    const window = windows.wWindowCreate(screen);
    var title: ?[*:0]u8 = windowhints.wNETWMGetWindowName(id);
    if (title != null) window.flags.net_has_title = true else title = properties.wGetName(id);

    // Those of the dock only pass through here
    var withdraw = readProperties(window, id, &info);
    const owner = readOwner(screen, window);
    window.focus_mode = attributes.focusMode(window);
    var place: Place = undefined;
    client_zig.wClientGetNormalHints(window, &info, &place.x, &place.y, &place.width, &place.height);
    client_zig.GetColormapWindows(window);

    var level: c_int = undefined;
    var workspace: c_int = -1;
    attributes.wWindowSetupInitialAttributes(window, &level, &workspace);
    findLeader(window, withdraw);

    setInitialState(window);
    if (screen.flags.startup and old_state >= 0) {
        if (old_state == c.IconicState) {
            window.flags.miniaturized = true;
        } else if (old_state == c.WithdrawnState) {
            withdraw = true;
        }
    }
    const saved = savedstates.find(if (window.main_window != c.None) window.main_window else id, windowhints.wNETWMGetPidForWindow(id));
    restoreStates(screen, window, saved, withdraw, &workspace);

    // A dialog of a window that is not miniaturized
    if (owner) |known| if (!known.flags.miniaturized and window.flags.miniaturized and !withdraw) {
        window.flags.miniaturized = false;
        if (window.wm_hints) |hints| hints.initial_state = c.NormalState;
    };
    const wanted_workspace = startWorkspace(screen, window, owner, workspace);
    workspace = wanted_workspace orelse workspaces.forNewWindows(screen);

    const old_place = if (saved) |known| known.state.place else null;
    if (old_place) |old| {
        place.width = old.width;
        place.height = old.height;
    }
    windowplace.wWindowConstrainSize(window, &place.width, &place.height);
    const placed = place.choose(screen, window, owner, old_place);
    windowtypes.wNETWMPositionSplash(window, &place.x, &place.y, @bitCast(place.width), @bitCast(place.height));
    if (workspacesets.areSeveral(screen)) {
        // The place and the workspace have to be on the same monitor
        const head = xinerama.wGetHeadForRect(screen, place.rect());
        const its = workspaces.at(screen, workspace).set;
        if (its.head != head) {
            if (wanted_workspace != null) {
                const from = xinerama.wGetRectForHead(screen, head);
                const to = xinerama.wGetRectForHead(screen, its.head.?);
                place.x +%= to.pos.x -% from.pos.x;
                place.y +%= to.pos.y -% from.pos.y;
                place.limitTo(to);
            } else workspace = workspacesets.ofHead(screen, head).current;
        }
    }
    if (window.flags.urgent and !isOmnipresent(window)) window.flags.omnipresent = true;

    addFrame(window, level, workspace, place, &info);
    if (!placed) place.addFrame(screen, window);
    windowplace.wWindowConfigure(window, place.x, place.y, @bitCast(place.width), @bitCast(place.height));
    // It has another parent now
    x11_client.wWindowSynthConfigureNotify(window);

    const raise = window.main_window != c.None and joinApplication(window, workspace);
    windowframe.listenToCore(window);
    x11_client.wClientKeepAlive(window);
    x11_client.wClientLower(window);

    const flags = &window.flags;
    if (!flags.miniaturized and (workspaces.isVisible(screen, workspace) or isOmnipresent(window)) and !flags.hidden and !withdraw) {
        show(screen, window);
    }
    window.frame.?.core.stacking.?.child_of = if (owner) |known| known.frame.?.core else null;
    windows.addToList(screen, window);
    // Or the old windows of the program would be above it
    if (raise) stacking.wRaiseFrame(window.frame.?.core);

    // The application has to be there for this
    windowframe.wWindowUpdateName(window, title);
    if (title != null) common.free(title);
    input.wUngrabServer();

    framewin.wFrameWindowChangeState(window.frame.?, .unfocused);
    if (!flags.miniaturized and workspaces.isVisible(screen, workspace) and !flags.hidden) {
        const wants = preferences.auto_focus or (owner != null and owner.?.flags.focused);
        // Not if the pointer is on another screen
        if (wants and !hasAttribute(window, "no_focusable") and input.wQueryPointer(screen, null, null, null, null)) {
            switch (attention.focusFor(screen, window, owner)) {
                .take => focus.wSetFocusTo(screen, window),
                .leave => {},
                .ask => attention.want(window),
            }
        }
    }
    if (flags.demands_attention) attention.show(window);
    windows.wWindowResetMouseGrabs(window);
    if (!hasAttribute(window, "no_bind_keys")) windows.wWindowSetKeyGrabs(window);
    notifications.managed.tell(window);
    colormap.wColormapInstallForWindow(screen, screen.cmap_window);
    notifications.observe(&notifications.window_appearance, window, windowframe.settingsChanged);
    if (saved) |known| savedstates.remove(known);

    if (withdraw) {
        flags.mapped = false;
        client_zig.wClientSetState(window, c.WithdrawnState, c.None);
        unmanage.wUnmanageWindow(window, .restored);
        return null;
    }
    return window;
}

/// Whether it does not want to be shown, because it is for the dock.
fn readProperties(window: *Window, id: c.Window, info: *const x11_client.Info) bool {
    const flags = &window.flags;
    objects.wObjectAdd(id, &window.client_descriptor);
    flags.shaped = x11_client.wClientIsShaped(id);
    const name = properties.PropGetWMClass(id);
    window.wm_class = name.class;
    window.wm_instance = name.instance;
    window.client_win = id;
    window.old_border_width = @truncate(info.border_width);
    x11_client.wClientTakeOver(window);

    const class = std.mem.span(name.class);
    flags.is_dockapp = std.mem.eql(u8, class, "DockApp");
    flags.is_gnustep = std.mem.eql(u8, class, "GNUstep");
    if (!flags.is_dockapp) flags.fullscreen_monitors[0] = -1;
    window.wm_gnustep_attr = properties.PropGetGNUstepWMAttr(id);

    window.client_leader = properties.PropGetClientLeader(id);
    if (window.client_leader != c.None) window.main_window = window.client_leader;
    window.group_id = c.None;
    window.wm_hints = properties.wGetHints(id);
    if (window.wm_hints) |hints| {
        if (hints.flags & c.StateHint != 0) {
            if (hints.initial_state == c.IconicState) {
                flags.miniaturized = true;
            } else if (hints.initial_state == c.WithdrawnState) {
                flags.is_dockapp = true;
            }
        }
        if (hints.flags & c.WindowGroupHint != 0) {
            window.group_id = hints.window_group;
            // It matters more than the other leader
            window.main_window = window.group_id;
        }
        if (hints.flags & c.XUrgencyHint != 0) {
            flags.urgent = true;
            superfluous.wAppBounceWhileUrgent(objects.wApplicationOf(window.main_window));
        }
    }
    properties.PropGetProtocols(id, &window.protocols);
    return flags.is_dockapp;
}

/// For a dialog, the window that it belongs to if we manage that.
fn readOwner(screen: *const screens.Screen, window: *Window) ?*Window {
    if (!properties.wGetTransientFor(window.client_win, &window.transient_for)) {
        window.transient_for = c.None;
        return null;
    }
    if (window.transient_for == c.None or window.transient_for == window.client_win) {
        window.transient_for = screen.root_win;
        return null;
    }
    const owner: *Window = windows.wWindowFor(window.transient_for) orelse return null;
    if (owner.main_window != c.None) window.main_window = owner.main_window;
    return owner;
}

fn findLeader(window: *Window, withdraw: bool) void {
    // For programs that do not know about such things
    if (hasAttribute(window, "emulate_appicon")) window.main_window = window.client_win;
    leaders.completeProperties(window);
    window.orig_main_window = window.main_window;

    const main = window.main_window;
    const client = &window.client_flags;
    if (window.flags.is_gnustep or window.flags.is_dockapp) client.shared_appicon = false;
    if (main == c.None) return;
    if (properties.wHasProperty(main, global.atom.wmaker.menu)) client.shared_appicon = false;
    const application: ?*const applications.Application = objects.wApplicationOf(main);
    if (application) |known| if (known.app_icon != null) {
        client.shared_appicon = false;
    };
    if (!withdraw and hasAttribute(window, "shared_appicon")) leaders.share(window);
}

fn setInitialState(window: *Window) void {
    const flags = &window.flags;
    if (hasAttribute(window, "start_miniaturized") and !hasAttribute(window, "no_miniaturizable")) flags.miniaturized = true;
    if (hasAttribute(window, "start_maximized") and common.isResizable(window)) flags.maximized = .both;
    windowhints.wNETWMCheckInitialClientState(window);
}

/// `saved` is from the last session.
fn restoreStates(screen: *screens.Screen, window: *Window, saved: ?*const savedstates.Saved, withdraw: bool, workspace: *c_int) void {
    const flags = &window.flags;
    const session: ?*const savedstates.State = if (saved) |known| &known.state else null;
    if (session) |state| if (!withdraw) {
        if (state.hidden) flags.hidden = true;
        if (state.shaded and !hasAttribute(window, "no_shadeable")) flags.shaded = true;
        if (state.miniaturized and !hasAttribute(window, "no_miniaturizable")) flags.miniaturized = true;
        if (state.maximized) |directions| flags.maximized = directions;
        workspace.* = sessionWorkspace(screen, window, state);
    };

    // This matters more
    const restart = savedstates.beforeRestart(window.client_win);
    defer if (restart) |state| state.free();
    if (restart) |state| {
        flags.shaded = state.shaded;
        flags.hidden = state.hidden;
        flags.miniaturized = state.miniaturized;
        flags.maximized = state.maximized.?;
        if (flags.maximized.any()) window.old_geometry = state.place.?;
        workspace.* = state.workspace;
    }

    var shortcuts: c_uint = if (session) |state| state.window_shortcuts else 0;
    if (shortcuts == 0) if (restart) |state| {
        shortcuts = state.window_shortcuts;
    };
    for (&screen.shortcutWindows, 0..) |*list, i| {
        if (shortcuts & @as(c_uint, 1) << @intCast(i) == 0) continue;
        windowlist.add(list, window);
    }

    const session_mark: ?[*:0]const u8 = if (session) |state| state.mark_key else null;
    const restart_mark: ?[*:0]const u8 = if (restart) |state| state.mark_key else null;
    if (session_mark orelse restart_mark) |mark| windows.wWindowSetMark(window, mark);
}

fn sessionWorkspace(screen: *screens.Screen, window: *const Window, state: *const savedstates.State) c_int {
    if (isOmnipresent(window)) return workspaces.forNewWindows(screen);
    const wanted = wdefaults.wDefaultGetStartWorkspace(screen, window.wm_instance, window.wm_class);
    if (wanted >= 0 and wanted < screen.workspaceCount()) return wanted;
    return if (state.workspace >= screen.workspaceCount()) workspaces.forNewWindows(screen) else state.workspace;
}

/// Null if nothing says where the window belongs. `known` is negative if nothing did so far.
fn startWorkspace(screen: *screens.Screen, window: *const Window, owner: ?*const Window, known: c_int) ?c_int {
    if (workspacesets.areSeveral(screen) and isOmnipresent(window)) return null;
    const count = screen.workspaceCount();
    if (known >= 0) return @rem(known, count);
    const wanted = wdefaults.wDefaultGetStartWorkspace(screen, window.wm_instance, window.wm_class);
    if (wanted >= 0 and wanted < count and !isOmnipresent(window)) return wanted;
    if (preferences.open_transients_with_parent) if (owner) |parent| return parent.frame.?.workspace;
    return null;
}

/// That of the frame, but the size is without it.
const Place = struct {
    x: c_int,
    y: c_int,
    width: c_uint,
    height: c_uint,

    fn rect(place: Place) geometry.Rect {
        return .{ .pos = .{ .x = place.x, .y = place.y }, .size = .{ .width = place.width, .height = place.height } };
    }

    /// False if it stays where the program wants it.
    fn choose(place: *Place, screen: *screens.Screen, window: *Window, owner: ?*const Window, old_place: ?Window.Place) bool {
        const flags = &window.flags;
        const by_hand = preferences.window_placement == .manual;
        const wishes = window.normal_hints.?.flags;
        var where: c_int = undefined;
        if (old_place) |old| {
            place.x = old.x;
            place.y = old.y;
            // Its monitor may be gone
            const head = xinerama.wGetRectPlacementInfo(screen, place.rect(), &where);
            if (where & xinerama.is_dead != 0) place.bringTo(screen, head);
            return true;
        }
        if ((window.transient_for == c.None or !by_hand) and !screen.flags.startup and
            !flags.miniaturized and !flags.maximized.any() and wishes & (c.USPosition | c.PPosition) == 0)
        {
            if (owner != null and owner.?.flags.mapped) {
                place.putOn(screen, owner.?);
            } else {
                placement.PlaceWindow(window, &place.x, &place.y, place.width, place.height);
            }
            if (by_hand and hasAttribute(window, "dont_move_off")) place.bringInside(screen);
            return true;
        }
        if (screen.xine_info.count() != 0 and wishes & c.PPosition != 0) {
            const head = xinerama.wGetRectPlacementInfo(screen, place.rect(), &where);
            if (where & xinerama.is_on_multiple != 0) {
                place.limitTo(xinerama.wGetRectForHead(screen, head));
            } else if (where & xinerama.is_dead != 0) {
                place.bringTo(screen, xinerama.wGetHeadForPointerLocation(screen));
            }
        }
        return false;
    }

    /// Near the middle of its owner, on the same monitor.
    fn putOn(place: *Place, screen: *screens.Screen, owner: *const Window) void {
        const frame: *const framewin.Frame = owner.frame.?;
        const core: *const cores.Core = frame.core;
        const offset = @max(20, 2 * @as(c_int, frame.top_width));
        place.x = owner.frame_x +% distance(core.width, place.width, 2) +% offset;
        place.y = owner.frame_y +% distance(core.height, place.height, 3) +% offset;
        const head = xinerama.wGetHeadForRect(screen, .{
            .pos = .{ .x = owner.frame_x, .y = owner.frame_y },
            .size = .{ .width = @bitCast(core.width), .height = @bitCast(core.height) },
        });
        place.limitTo(xinerama.wGetRectForHead(screen, head));
    }

    fn distance(outer: c_int, inner: c_uint, part: c_int) c_int {
        return @intCast(@abs(@divTrunc(outer -% @as(c_int, @bitCast(inner)), part)));
    }

    /// Of a window that is too large, the right and the lower edge count.
    fn limitTo(place: *Place, area: geometry.Rect) void {
        limit(&place.x, place.width, area.pos.x, area.size.width);
        limit(&place.y, place.height, area.pos.y, area.size.height);
    }

    fn limit(position: *c_int, length: c_uint, start: c_int, available: c_uint) void {
        const end = @as(c_uint, @bitCast(start)) +% available;
        if (position.* < start) {
            position.* = start;
        } else if (@as(c_uint, @bitCast(position.*)) +% length > end) {
            position.* = @bitCast(end -% length);
        }
    }

    /// From a place that is on no monitor. It may be to the left of all, or above.
    fn bringTo(place: *Place, screen: *screens.Screen, head: c_int) void {
        const area = xinerama.wGetRectForHead(screen, head);
        place.x = scaled(place.x, area.pos.x, area.size.width, screen.scr_width);
        place.y = scaled(place.y, area.pos.y, area.size.height, screen.scr_height);
        place.bringInside(screen);
    }

    fn scaled(position: c_int, start: c_int, length: c_uint, whole: c_int) c_int {
        return @truncate(start + @divTrunc(@as(i64, position) * @as(c_int, @bitCast(length)), whole));
    }

    fn bringInside(place: *Place, screen: *screens.Screen) void {
        _ = screens.wScreenBringInside(screen, &place.x, &place.y, @bitCast(place.width), @bitCast(place.height));
    }

    /// The program does not know of the frame. With some gravities, its window should stay
    /// where it is.
    fn addFrame(place: *Place, screen: *const screens.Screen, window: *Window) void {
        // After a crash, it is where it was in its old frame. See startup.zig
        if (screen.flags.startup and preferences.flags.start == .after_crash) return;
        var x: c_int = undefined;
        var y: c_int = undefined;
        client_zig.wClientGetGravityOffsets(window, &x, &y);
        const frame: *const framewin.Frame = window.frame.?;
        if (y > 0) {
            place.y -%= @as(c_int, frame.top_width) + frame.bottom_width;
        } else if (window.normal_hints.?.win_gravity == c.StaticGravity) {
            place.y -%= frame.top_width;
        }
    }
};

fn addFrame(window: *Window, level: c_int, workspace: c_int, place: Place, info: *const x11_client.Info) void {
    var parts: c_int = framewin.features.left_button | framewin.features.right_button;
    if (common.hasTitlebar(window)) parts |= framewin.features.titlebar;
    if (common.hasResizebar(window)) parts |= framewin.features.resizebar;
    if (common.hasBorder(window)) parts |= framewin.features.border;
    const frame = windowframe.create(window, level, place.rect(), parts, info);
    windowhints.wNETWMCheckInitialFrameState(window);
    windowframe.wWindowUpdateButtonImages(window);
    windowframe.hideButtons(window);
    windowframe.listen(window);
    windowframe.listenToButtons(window);
    frame.workspace = @truncate(workspace);
    x11_client.wClientEnterFrameQuietly(window);
}

/// Whether other windows of it have appeared.
fn joinApplication(window: *Window, workspace: c_int) bool {
    // Not all leaders know that they are
    const leader: ?*Window = windows.wWindowFor(window.main_window);
    if (leader) |known| if (known.main_window == c.None) {
        known.main_window = known.client_win;
    };

    const application: *applications.Application = applications.wApplicationCreate(window) orelse return false;
    application.last_workspace = workspace;
    var appeared = false;
    if (window.flags.hidden) {
        // It was, before a restart
        application.flags.hidden = true;
    } else if (application.flags.hidden) {
        if (hasAttribute(application.main_window_desc, "start_hidden")) {
            window.flags.hidden = true;
        } else {
            hide.wUnhideApplication(application, .{});
            appeared = true;
        }
    }
    superfluous.wAppBounce(application);
    return appeared;
}

fn show(screen: *const screens.Screen, window: *Window) void {
    // Some programs crash if this comes later
    const hints = window.wm_hints;
    const has_wish = hints != null and hints.?.flags & c.StateHint != 0;
    client_zig.wClientSetState(window, if (has_wish) hints.?.initial_state else c.NormalState, c.None);

    const is_dialog = window.transient_for != c.None and window.transient_for != screen.root_win;
    // If the focus follows the pointer, the window would get it too late, after the animation
    const can_wait = preferences.focus_mode == .click or preferences.auto_focus;
    if (preferences.superfluous and !preferences.no_animations and !screen.flags.startup and !is_dialog and can_wait) {
        superfluous.DoWindowBirth(window);
    }
    windowplace.wWindowMap(window);
}

/// One of our own dialogs. `owner` can be None.
pub fn wManageInternalWindow(
    screen: *screens.Screen,
    id: c.Window,
    owner: c.Window,
    title: ?[*:0]const u8,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
) *Window {
    const window = windows.wWindowCreate(screen);
    notifications.observe(&notifications.window_appearance, window, windowframe.settingsChanged);
    window.flags.internal_window = true;
    const client = &window.client_flags;
    client.omnipresent = true;
    client.no_shadeable = true;
    client.no_resizable = true;
    client.no_miniaturizable = true;
    window.focus_mode = .passive;
    window.client_win = id;
    window.transient_for = owner;
    window.client = .{ .x = x, .y = y, .width = @bitCast(width), .height = @bitCast(height) };
    window.frame_x = x;
    window.frame_y = y;

    const place: Place = .{ .x = x, .y = y, .width = @bitCast(width), .height = @bitCast(height) };
    const frame = windowframe.create(window, windowlevels.floating, place.rect(), framewin.features.right_button | framewin.features.border | framewin.features.titlebar, null);
    objects.wObjectAdd(id, &window.client_descriptor);
    _ = framewin.wFrameWindowChangeTitle(frame, title);
    windowframe.wWindowUpdateButtonImages(window);
    framewin.wFrameWindowHideButton(frame, framewin.features.right_button);
    windowframe.listen(window);
    frame.workspace = @truncate(workspaces.forNewWindows(screen));
    window.client.y +%= frame.top_width;

    x11_client.wClientEnterFrame(window);
    windowplace.wWindowConfigure(window, x, y, width, height);
    windowframe.listenToCore(window);
    x11_client.wClientLower(window);
    cores.wCoreMapChildren(frame.core);

    const parent: ?*const Window = if (owner != screen.root_win) windows.wWindowFor(owner) else null;
    frame.core.stacking.?.child_of = if (parent) |known| known.frame.?.core else null;
    windows.addToList(screen, window);

    framewin.wFrameWindowChangeState(frame, .unfocused);
    focus.wSetFocusTo(screen, window);
    windows.wWindowResetMouseGrabs(window);
    windows.wWindowSetKeyGrabs(window);
    return window;
}
