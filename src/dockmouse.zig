//! What the mouse does with the icons of the dock, the clip and the drawers.

const common = @import("common.zig");
const timers = @import("timers.zig");
const dock_file = @import("dock.zig");
const drawers = @import("drawers.zig");
const launching = @import("docklaunch.zig");
const dockmenu = @import("dockmenu.zig");
const objects = @import("x11/objects.zig");
const slots = @import("dockslots.zig");
const superfluous_zig = @import("superfluous.zig");
const aboutpanels = @import("aboutpanels.zig");
const appicons = @import("appicon.zig");
const applications = @import("application.zig");
const arrange = @import("arrange.zig");
const clicks = @import("clicks.zig");
const cores = @import("x11/window.zig");
const cursors = @import("x11/cursors.zig");
const events = @import("x11/events.zig");
const global = @import("global.zig");
const hide = @import("hide.zig");
const iconpaint = @import("iconpaint.zig");
const icons = @import("icon.zig");
const input = @import("x11/input.zig");
const menus = @import("menu.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const slide = @import("slide.zig");
const workspaces = @import("workspace.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;

const AppIcon = dock_file.AppIcon;
const Dock = dock_file.Dock;
const Screen = dock_file.Screen;
const coreOf = dock_file.coreOf;
const iconSize = dock_file.iconSize;
const iconsOf = dock_file.iconsOf;
const position = dock_file.position;
const screenOf = dock_file.screenOf;

/// The icon belongs to a dock now.
pub fn listen(icon: *AppIcon) void {
    const descriptor = &coreOf(icon).descriptor;
    descriptor.handle_mousedown = pressed;
    descriptor.handle_enternotify = entered;
    descriptor.handle_leavenotify = leftIcon;
    descriptor.owner = .{ .dock_icon = icon };
}

/// Null if the window is not an icon in a dock.
fn dockOf(object: *const objects.Object) ?*Dock {
    return switch (object.owner) {
        .dock_icon => |icon| icon.dock,
        else => null,
    };
}

fn has(event: *const events.Event, modifiers: c_uint) bool {
    return event.state & modifiers != 0;
}

fn hasModifier(event: *const events.Event) bool {
    return has(event, preferences.modifier_mask);
}

// Clicks

fn pressed(object: *objects.Object, event: *events.Event) void {
    const icon = object.owner.dock_icon;
    const dock: *Dock = icon.dock.?;
    const screen = screenOf(icon);
    if (icon.editing or global.program.state == .modal) return;

    screen.last_dock = dock;
    if (dock.menu.flags.mapped) menus.wMenuUnmap(dock.menu);

    const is_main = icon.xindex == 0 and icon.yindex == 0;
    const is_clip = dock.type == .clip;
    const button: Button = .at(event.x, event.y);
    // The buttons of the clip react to each click
    if (clicks.IsDoubleClick(screen, event) and !(is_clip and is_main and button != .none)) return open(icon, event);

    switch (event.button) {
        c.Button1 => {
            if (hasModifier(event)) dock_file.wDockLower(dock) else dock_file.wDockRaise(dock);
            if (has(event, c.ShiftMask) and !dock_file.isMainClipIcon(icon) and dock.type != .dock) return icons.wIconSelect(icon.icon);
            if (is_main) {
                const has_buttons = is_clip or (dock.type == .dock and preferences.flags.clip_merged_in_dock);
                if (button != .none and has_buttons) hold(icon, event) else moveDock(dock, icon, event);
            } else if (!appicons.wHandleAppIconMove(icon, event) and preferences.single_click) open(icon, event);
        },
        c.Button2 => if (dock_file.isMainClipIcon(icon)) {
            openWorkspaceMenu(screen, event);
        } else if (is_clip and has(event, c.ShiftMask)) {
            _ = dock_file.wClipMakeIconOmnipresent(icon, !icon.omnipresent);
        } else if (!icon.running or has(event, c.ControlMask)) launching.launch(icon, .paste),
        c.Button3 => {
            if (event.send_event and !input.wGrabPointer(coreOf(icon).window, true, input.drag_events, cursors.shapes.normal))
                return common.warning(@src(), "pointer grab failed for dockicon menu", .{});
            dockmenu.open(dock, icon, event);
        },
        c.Button4 => if (is_clip) workspaces.wWorkspaceRelativeChange(screen, 1),
        c.Button5 => if (is_clip) workspaces.wWorkspaceRelativeChange(screen, -1),
        else => {},
    }
}

fn openWorkspaceMenu(screen: *Screen, event: *events.Event) void {
    if (screen.clip_ws_menu == null) screen.clip_ws_menu = workspaces.wWorkspaceMenuMake(screen, false);
    const menu = screen.clip_ws_menu.?;
    workspaces.wWorkspaceMenuUpdate(screen, menu);
    dockmenu.show(menu, dockmenu.centered(screen, menu, event), event);
}

/// A double click, or a single one if the user prefers that.
fn open(icon: *AppIcon, event: *const events.Event) void {
    const dock: *Dock = icon.dock.?;
    const screen: *Screen = dock.screen_ptr;
    if (icon.icon.owner != null and !has(event, c.ControlMask)) return goTo(icon, event);
    if (event.button != c.Button1) return;

    const can_launch = !icon.running or has(event, c.ControlMask);
    if (hasModifier(event)) {
        dock_file.toggleLowered(dock);
    } else if (dock_file.isMainClipIcon(icon)) {
        if (Button.at(event.x, event.y) != .none) {
            hold(icon, event);
        } else if (!preferences.flags.clip_merged_in_dock) {
            dock_file.toggleCollapsed(dock);
        } else if (icon.command == null) {
            aboutpanels.wShowInfoPanel(screen);
        } else if (can_launch) launching.launch(icon, .click);
    } else if (drawers.isMainIcon(icon)) {
        dock_file.toggleCollapsed(dock);
    } else if (icon.command != null) {
        if (can_launch) launching.launch(icon, .click);
    } else if (icon.xindex == 0 and icon.yindex == 0 and dock.type == .dock) aboutpanels.wShowInfoPanel(screen);
}

/// To the workspace where the program was used last, or it comes here.
fn goTo(icon: *AppIcon, event: *const events.Event) void {
    const screen = screenOf(icon);
    const leader = icon.icon.owner.?.main_window;
    const application: *applications.Application = objects.wApplicationOf(leader).?;
    const comes_here = has(event, c.ShiftMask);
    if (!comes_here and !workspaces.isVisible(screen, application.last_workspace)) workspaces.wWorkspaceChange(screen, application.last_workspace);
    // It may quit during the change of the workspace, and again here
    hide.wUnhideApplication(objects.wApplicationOf(leader), .{ .all = event.button == c.Button2, .bring_here = comes_here });
    if (hasModifier(event) and objects.wApplicationOf(leader) != null) hide.wHideOtherApplications(icon.icon.owner);
}

// The buttons in the corners of the clip

const Button = enum {
    none,
    back,
    forward,

    fn at(x: c_int, y: c_int) Button {
        const size = iconSize();
        if (x < 0 or y < 0 or x >= size or y >= size) return .none;
        const length = @divTrunc((c.CLIP_BUTTON_SIZE + 2) * size, 64);
        if (y <= length - (size - 1 - x)) return .forward;
        if (x <= length - (size - 1 - y)) return .back;
        return .none;
    }

    fn show(button: Button, icon: *AppIcon) void {
        const clip: *Dock = icon.dock.?;
        clip.lclip_button_pushed = button == .back;
        clip.rclip_button_pushed = button == .forward;
        iconpaint.wIconPaint(icon.icon);
    }
};

/// Changes the workspace if the pointer is still above a button at the end.
fn hold(icon: *AppIcon, press: *const events.Event) void {
    const clip: *Dock = icon.dock.?;
    const screen: *Screen = clip.screen_ptr;
    var button: Button = .at(press.x, press.y);
    button.show(icon);
    while (true) {
        var event: events.Event = undefined;
        events.wWaitForEvent(c.ExposureMask | c.ButtonMotionMask | c.ButtonReleaseMask | c.ButtonPressMask, &event);
        switch (event.type) {
            c.Expose => events.wHandleEvent(&event),
            c.MotionNotify => {
                const now: Button = .at(event.x, event.y);
                if (now == button) continue;
                button = now;
                button.show(icon);
            },
            c.ButtonRelease => if (event.button == press.button) break,
            else => {},
        }
    }
    clip.lclip_button_pushed = false;
    clip.rclip_button_pushed = false;

    const current = workspaces.ofClip(clip);
    const place = workspaces.positionOf(screen, current);
    const last = workspaces.countOf(screen, current) - 1;
    const can_add = preferences.ws_advance or has(press, c.ControlMask);
    const cycles = preferences.ws_cycle;
    const wanted: ?c_int = switch (button) {
        .forward => if (place == last and can_add and screen.workspaceCount() < c.MAX_WORKSPACES)
            workspaces.makeUpTo(screen, current, last + 1)
        else if (place < last or cycles) workspaces.around(screen, current, 1) else null,
        .back => if (place > 0 or cycles) workspaces.around(screen, current, -1) else null,
        .none => null,
    };
    if (wanted) |number| workspaces.wWorkspaceChange(screen, number);
    iconpaint.wIconPaint(icon.icon);
}

// Moving all of them

/// Until the button is released.
fn moveDock(dock: *Dock, main: *AppIcon, press: *const events.Event) void {
    if (!input.wGrabPointer(coreOf(main).window, true, input.drag_events, cursors.shapes.normal))
        common.warning(@src(), "pointer grab failed for dock move", .{});
    var move: Move = .{
        .dock = dock,
        .main = main,
        .screen = dock.screen_ptr,
        .press = press,
        .x = main.x_pos,
        .y = main.y_pos,
        .shadow_x = main.x_pos,
        .shadow_y = main.y_pos,
        .was_right = dock.on_right_side,
        .old_x = dock.x_pos,
    };
    // It may change until the end
    const superfluous = preferences.superfluous;
    if (dock.type == .drawer) move.showShadow(superfluous);

    while (true) {
        var event: events.Event = undefined;
        events.wWaitForEvent(c.PointerMotionMask | c.ButtonReleaseMask | c.ButtonPressMask | c.ButtonMotionMask |
            c.ExposureMask | c.EnterWindowMask, &event);
        switch (event.type) {
            c.Expose => events.wHandleEvent(&event),
            c.MotionNotify => move.to(&event),
            c.ButtonRelease => if (event.button == press.button) break,
            // The pointer can be faster than the dock and enter something else
            else => {},
        }
    }
    input.wUngrabPointer();
    if (dock.type == .drawer) move.dropDrawer();
    if (superfluous) cores.wCoreSetBackground(move.screen.dock_shadow.?, .{ .red = 255, .green = 255, .blue = 255, .alpha = 255 });
}

const Move = struct {
    dock: *Dock,
    main: *AppIcon,
    screen: *Screen,
    press: *const events.Event,
    x: c_int,
    y: c_int,
    /// Where a drawer goes to
    shadow_x: c_int,
    shadow_y: c_int,
    /// Of the dock
    was_right: bool,
    old_x: c_int,
    has_begun: bool = false,

    fn showShadow(move: *Move, superfluous: bool) void {
        const shadow = move.screen.dock_shadow.?;
        const size = cast(c_uint, iconSize());
        cores.wCorePlaceUnder(shadow, coreOf(move.main));
        cores.wCoreMoveResize(shadow, move.x, move.y, size, size);
        if (superfluous) superfluous_zig.wShowGhostIcon(move.main.icon, shadow.window);
        cores.wCoreMap(shadow);
    }

    fn to(move: *Move, event: *const events.Event) void {
        const press = move.press;
        if (!move.has_begun) {
            if (@abs(press.x - event.x) < c.MOVE_THRESHOLD and @abs(press.y - event.y) < c.MOVE_THRESHOLD) return;
            input.wChangeGrabCursor(cursors.shapes.move);
            move.has_begun = true;
            return;
        }
        const dock = move.dock;
        const size = iconSize();
        move.x = event.x_root - press.x;
        move.y = event.y_root - press.y;
        switch (dock.type) {
            .clip => {
                _ = screens.wScreenKeepInside(move.screen, &move.x, &move.y, size, size);
                if (workspaces.keepClipInside(move.screen, workspaces.at(move.screen, workspaces.ofClip(dock)).set, move.x, move.y)) |inside| {
                    move.x = inside.x;
                    move.y = inside.y;
                }
                dock_file.move(dock, move.x, move.y);
            },
            .dock => {
                const is_right = if (move.was_right) event.x_root >= move.old_x - size else event.x_root > move.old_x + 2 * size;
                if (is_right != dock.on_right_side) {
                    dock.on_right_side = is_right;
                    dock_file.wDockSwap(dock);
                    arrange.wArrangeIcons(move.screen, false);
                }
                _ = screens.wScreenKeepInside(move.screen, &move.x, &move.y, size, size);
                dock_file.move(dock, dock.x_pos, move.y);
                if (preferences.flags.wrap_appicons_in_dock) move.wrap();
            },
            .drawer => {
                const real_dock: *Dock = move.screen.dock.?;
                var column: c_int = undefined;
                var row: c_int = undefined;
                if (slots.wDockSnapIcon(real_dock, move.main, move.x, move.y, &column, &row, true)) {
                    move.shadow_x = position(real_dock.x_pos, column);
                    move.shadow_y = position(real_dock.y_pos, row);
                    cores.wCoreMove(move.screen.dock_shadow.?, move.shadow_x, move.shadow_y);
                }
                dock_file.move(dock, move.x, move.y);
            },
        }
    }

    /// Icons that leave the screen come back on the other side of the dock.
    fn wrap(move: *Move) void {
        const dock = move.dock;
        for (iconsOf(dock)) |maybe| if (maybe) |icon| {
            const row = move.wrappedRow(icon) orelse continue;
            dock_file.wDockReattachIcon(dock, icon, icon.xindex, row.index);
        };
        for (drawers.of(dock)) |drawer| {
            const main = dock_file.mainIcon(drawer);
            const row = move.wrappedRow(main) orelse continue;
            dock_file.move(drawer, main.x_pos, row.y);
        }
    }

    fn wrappedRow(move: *Move, icon: *const AppIcon) ?struct { index: c_int, y: c_int } {
        const dock = move.dock;
        if (slots.isOnScreen(move.screen, icon.x_pos, icon.y_pos)) return null;
        const length = iconSize() * dock.maxIcons();
        const y = @rem(icon.y_pos +% length, length);
        const index = @divTrunc(y - dock.y_pos, iconSize());
        if (!slots.isOnScreen(move.screen, icon.x_pos, y)) return null;
        for (iconsOf(dock)) |maybe| if (maybe) |other| if (other.yindex == index) return null;
        if (drawers.inRow(move.screen, index) != null) return null;
        return .{ .index = index, .y = y };
    }

    fn dropDrawer(move: *Move) void {
        const drawer = move.dock;
        const shadow = move.screen.dock_shadow.?;
        const windows = gpa.alloc(c.Window, @intCast(drawer.icon_count)) catch common.oom();
        defer gpa.free(windows);
        // The one on the left is first
        const offset = if (drawer.on_right_side) drawer.icon_count - 1 else 0;
        for (iconsOf(drawer)) |maybe| if (maybe) |icon| {
            windows[@intCast(icon.xindex + offset)] = coreOf(icon).window;
        };
        const from = position(move.x, -offset);
        const target = position(move.shadow_x, -offset);
        slide.slide_windows(windows.ptr, drawer.icon_count, from, move.y, target, move.shadow_y);
        cores.wCoreUnmap(shadow);
        dock_file.move(drawer, move.shadow_x, move.shadow_y);
        cores.wCoreResize(shadow, @intCast(iconSize()), @intCast(iconSize()));
    }
};

// What happens some time after the pointer has come or gone

pub fn stopTimers(dock: *Dock) void {
    for ([_]*timers.Timer{
        &dock.auto_expand_magic,
        &dock.auto_collapse_magic,
        &dock.auto_raise_magic,
        &dock.auto_lower_magic,
    }) |timer| timers.stop(timer);
}

fn startTimer(timer: *timers.Timer, delay: c_int, comptime function: fn (*Dock) void, dock: *Dock) void {
    if (timer.* == 0) timer.* = timers.start(delay, dock, function);
}

/// The drawers are raised together with the dock.
fn raisedWith(dock: *Dock) *Dock {
    return if (dock.type == .drawer) dock.screen_ptr.dock.? else dock;
}

fn entered(object: *objects.Object, _: *events.Event) void {
    const dock = dockOf(object) orelse return;

    const raised = raisedWith(dock);
    timers.stop(&raised.auto_lower_magic);
    if (raised.auto_raise_lower) startTimer(&raised.auto_raise_magic, preferences.clip_auto_raise_delay, raise, raised);
    if (dock.type == .dock) return;
    timers.stop(&dock.auto_collapse_magic);
    if (dock.auto_collapse) startTimer(&dock.auto_expand_magic, preferences.clip_auto_expand_delay, expand, dock);
}

fn leftIcon(object: *objects.Object, _: *events.Event) void {
    left(dockOf(object) orelse return);
}

/// The pointer left an icon, maybe to another one of the dock.
pub fn left(dock: *Dock) void {
    var event: events.Event = undefined;
    // It is above a window that is gone, so it is still in the clip
    if (!events.wTakeEvent(c.EnterNotify, c.None, &event)) return;
    events.wPutBackEvent(&event);
    if (objects.wObjectOf(event.window)) |object| if (dockOf(object) == dock) return;

    const raised = raisedWith(dock);
    timers.stop(&raised.auto_raise_magic);
    if (raised.auto_raise_lower) startTimer(&raised.auto_lower_magic, preferences.clip_auto_lower_delay, lower, raised);
    if (dock.type == .dock) return;
    timers.stop(&dock.auto_expand_magic);
    if (dock.auto_collapse) startTimer(&dock.auto_collapse_magic, preferences.clip_auto_collapse_delay, collapse, dock);
}

fn collapse(dock: *Dock) void {
    if (dock.auto_collapse) {
        dock.collapsed = true;
        dock_file.wDockHideIcons(dock);
    }
    dock.auto_collapse_magic = 0;
}

fn expand(dock: *Dock) void {
    if (dock.auto_collapse) {
        dock.collapsed = false;
        dock_file.wDockShowIcons(dock);
    }
    dock.auto_expand_magic = 0;
}

fn lower(dock: *Dock) void {
    if (dock.auto_raise_lower) dock_file.wDockLower(dock);
    dock.auto_lower_magic = 0;
}

fn raise(dock: *Dock) void {
    if (dock.auto_raise_lower) dock_file.wDockRaise(dock);
    dock.auto_raise_magic = 0;
}
