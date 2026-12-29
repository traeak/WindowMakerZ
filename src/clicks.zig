//! What happens after a click, in particular on the root window.

const std = @import("std");
const common = @import("common.zig");
const rootmenu = @import("rootmenu.zig");
const shortcuts = @import("settingshortcuts.zig");
const selectwindows = @import("selectwindows.zig");
const switchmenu = @import("switchmenu.zig");
const balloon = @import("balloon.zig");
const events = @import("x11/events.zig");
const input = @import("x11/input.zig");
const menus = @import("menu.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const startup = @import("startup.zig");
const windowfocus = @import("windowfocus.zig");
const workspaces = @import("workspace.zig");
const c = common.c;

/// Whether it belongs to the click before. The next one starts from the beginning then.
pub fn IsDoubleClick(screen: *c.WScreen, event: *const c.WEvent) c.Bool {
    const longest: c.Time = @bitCast(@as(c_long, preferences.dblclick_time));
    if (screen.last_click_time == 0 or event.time -% screen.last_click_time > longest) return c.False;
    if (event.button != @as(c_uint, @bitCast(screen.last_click_button)) or event.window != screen.last_click_window) return c.False;
    screen.flags.next_click_is_not_double = true;
    screen.last_click_time = 0;
    return c.True;
}

pub fn pressed(event: *c.WEvent) void {
    const screen: *c.WScreen = startup.wScreenForRootWindow(event.root) orelse return;
    if (@hasDecl(c, "BALLOON_TEXT")) balloon.wBalloonHide(screen);
    if (preferences.disable_root_mouse == 0 and event.window == screen.root_win) onRootWindow(screen, event);

    // An action may have changed the window
    const object: *c.WObjDescriptor = objects.wObjectOf(event.subwindow) orelse objects.wObjectOf(event.window) orelse return;
    switch (object.parent_type) {
        // The click stopped the pointer
        c.WCLASS_WINDOW => {
            events.wWaitForServer();
            if (event.state & (preferences.modifier_mask | c.ControlMask) != 0) {
                input.wReleasePointer();
            } else {
                if (preferences.ignore_focus_click != 0) input.wReleasePointer();
                input.wPassClickOn();
            }
            events.wWaitForServer();
        },
        c.WCLASS_APPICON, c.WCLASS_MINIWINDOW, c.WCLASS_DOCK_ICON => if (event.state & preferences.modifier_mask != 0) {
            events.wWaitForServer();
            input.wReleasePointer();
            events.wWaitForServer();
        },
        else => {},
    }

    if (object.handle_mousedown) |handle| handle(object, event);

    if (screen.flags.next_click_is_not_double) {
        screen.flags.next_click_is_not_double = false;
    } else {
        screen.last_click_time = event.time;
        screen.last_click_button = @bitCast(event.button);
        screen.last_click_window = event.window;
    }
}

// X has no names for them
const button6 = 6;
const button7 = 7;
const button8 = 8;
const button9 = 9;

fn onRootWindow(screen: *c.WScreen, event: *c.WEvent) void {
    switch (event.button) {
        c.Button1 => act(screen, event, preferences.mouse_button1),
        c.Button2 => act(screen, event, preferences.mouse_button2),
        c.Button3 => act(screen, event, preferences.mouse_button3),
        button8 => act(screen, event, preferences.mouse_button8),
        button9 => act(screen, event, preferences.mouse_button9),
        c.Button4 => turn(screen, preferences.mouse_wheel_scroll, true),
        c.Button5 => turn(screen, preferences.mouse_wheel_scroll, false),
        button6 => turn(screen, preferences.mouse_wheel_tilt, false),
        button7 => turn(screen, preferences.mouse_wheel_tilt, true),
        else => {},
    }
}

fn turn(screen: *c.WScreen, action: c_int, forward: bool) void {
    switch (action) {
        preferences.root_action.switch_workspaces => workspaces.wWorkspaceRelativeChange(screen, if (forward) 1 else -1),
        preferences.root_action.switch_windows => focusNeighbour(screen, forward),
        else => {},
    }
}

fn focusNeighbour(screen: *c.WScreen, forward: bool) void {
    if (forward) windowfocus.wWindowFocusNext(screen.focused_window, c.True) else windowfocus.wWindowFocusPrev(screen.focused_window, c.True);
}

fn act(screen: *c.WScreen, event: *c.WEvent, action: c_int) void {
    switch (action) {
        preferences.root_action.select_windows => {
            selectwindows.unselectAll(screen);
            selectwindows.drawFrame(screen, event);
            if (preferences.close_rootmenu_left_right_click != 0) closeRootMenu(screen);
        },
        preferences.root_action.open_applications => {
            rootmenu.OpenRootMenu(screen, event.x_root, event.y_root, c.False);
            if (screen.root_menu) |menu| giveTo(menu, event);
        },
        preferences.root_action.open_window_list => {
            switchmenu.OpenSwitchMenu(screen, event.x_root, event.y_root, c.False);
            if (screen.switch_menu) |menu| giveTo(menu, event);
        },
        preferences.root_action.previous_workspace => workspaces.wWorkspaceRelativeChange(screen, -1),
        preferences.root_action.next_workspace => workspaces.wWorkspaceRelativeChange(screen, 1),
        preferences.root_action.previous_window => focusNeighbour(screen, false),
        preferences.root_action.next_window => focusNeighbour(screen, true),
        else => {},
    }
}

fn closeRootMenu(screen: *c.WScreen) void {
    const menu = screen.root_menu orelse return;
    menus.wMenuDestroy(menu, c.True);
    screen.root_menu = null;
    // A new one, with its shortcuts
    rootmenu.wRootMenuReparse(screen);
    shortcuts.rebuildTree();
}

/// The menu goes on with the click that opened it.
fn giveTo(menu: *c.WMenu, event: *c.WEvent) void {
    const shown = if (menu.brother.*.flags.mapped) menu.brother else menu;
    event.window = shown.*.frame.*.core.*.window;
}
