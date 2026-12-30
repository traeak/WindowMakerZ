//! What clicks on a window and its frame do.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const cursors = @import("x11/cursors.zig");
const directions_zig = @import("directions.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const framepaint = @import("framepaint.zig");
const framewin = @import("framewin.zig");
const global = @import("global.zig");
const hide = @import("hide.zig");
const input = @import("x11/input.zig");
const keyboard = @import("x11/keyboard.zig");
const maximize = @import("maximize.zig");
const miniaturize = @import("miniaturize.zig");
const movewindow = @import("movewindow.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const c = common.c;
const hasAttribute = common.hasAttribute;
const programsettings = @import("programsettings.zig");
const resizewindow = @import("resizewindow.zig");
const shade = @import("shade.zig");
const stacking = @import("stacking.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const winmenu = @import("winmenu.zig");
const x11_client = @import("x11/client.zig");
const xinerama = @import("xinerama.zig");

const Window = windows.Window;
const Core = cores.Core;

fn windowOf(data: ?*anyopaque) *Window {
    return @ptrCast(@alignCast(data));
}

/// Without the state of keys like NumLock. The menu of the window disappears.
fn begin(window: *Window, event: *events.Event) void {
    event.state &= global.shortcut.modifiers_mask;
    winmenu.CloseWindowMenu(window.screen_ptr);
}

fn focusIfClicked(window: *Window, event: *const events.Event) void {
    if (preferences.focus_mode != preferences.focus.click or event.state & c.ControlMask != 0) return;
    if (!hasAttribute(window, "no_focusable")) focus.wSetFocusTo(window.screen_ptr, window);
}

fn hasModifier(event: *const events.Event) bool {
    return event.state & preferences.modifier_mask != 0;
}

/// The click may have been on a part that is not the one that gets the events now.
fn grab(event: *const events.Event, core: *const Core, by_owner: c.Bool) bool {
    return event.window == core.window or input.wGrabPointer(core.window, by_owner, input.drag_events, cursors.shapes.normal) != 0;
}

pub fn resizebarPressed(_: [*c]Core, data: ?*anyopaque, event_: [*c]events.Event) callconv(.c) void {
    const window = windowOf(data);
    const event: *events.Event = event_;
    begin(window, event);
    focusIfClicked(window, event);
    if (event.button == c.Button1) stacking.wRaiseFrame(window.frame.*.core);
    if (!grab(event, window.frame.*.resizebar, c.True)) return;
    if (hasModifier(event)) {
        _ = movewindow.wMouseMoveWindow(window, event);
    } else {
        resizewindow.wMouseResizeWindow(window, event);
    }
    input.wUngrabPointer();
}

pub fn titlePressed(_: [*c]Core, data: ?*anyopaque, event_: [*c]events.Event) callconv(.c) void {
    const window = windowOf(data);
    const event: *events.Event = event_;
    const frame: *framewin.Frame = window.frame;
    begin(window, event);
    focusIfClicked(window, event);

    switch (event.button) {
        c.Button1, c.Button2 => {
            if (event.button == c.Button1) {
                if (hasModifier(event)) stacking.wLowerFrame(frame.core) else stacking.wRaiseFrame(frame.core);
            }
            if (event.state & c.ShiftMask != 0 and event.state & c.ControlMask == 0) return toggleSelection(window);
            if (!grab(event, frame.titlebar, c.False)) return;
            _ = movewindow.wMouseMoveWindow(window, event);
        },
        c.Button3 => {
            if (event.state != 0 or window.flags.internal_window or global.program.state == .modal) return;
            if (!grab(event, frame.titlebar, c.False)) return;
            winmenu.OpenWindowMenu(window, event.x_root, window.frame_y + frame.top_width, c.False);
            // The user can keep the button and choose with it
            const menu = &window.screen_ptr.*.window_menu.*.menu.*.descriptor;
            event.send_event = c.True;
            menu.handle_mousedown.?(menu, event);
        },
        else => return,
    }
    input.wUngrabPointer();
}

fn toggleSelection(window: *Window) void {
    focus.wSelectWindow(window, @intFromBool(!window.flags.selected));
}

var wheel_up: c_uint = c.Button4;
var wheel_down: c_uint = c.Button5;

/// These are among the settings for all programs with our widgets, and are read once.
pub fn readWheelButtons() void {
    const up = wheelButton("MouseWheelUp") orelse c.Button4;
    const down = wheelButton("MouseWheelDown") orelse c.Button5;
    if (up == down) return;
    wheel_up = up;
    wheel_down = down;
}

/// From "Button1" to "Button5".
fn wheelButton(setting: [:0]const u8) ?c_uint {
    const name = programsettings.string(setting) orelse return null;
    const digits = std.mem.cutPrefix(u8, name, "Button") orelse return null;
    if (digits.len != 1 or digits[0] < '1' or digits[0] > '5') return null;
    return digits[0] - '0';
}

pub fn titleDoubleClicked(_: [*c]Core, data: ?*anyopaque, event_: [*c]events.Event) callconv(.c) void {
    const window = windowOf(data);
    const event: *events.Event = event_;
    event.state &= global.shortcut.modifiers_mask;
    const button = event.button;
    if (button == c.Button1) {
        enlarge(window, event.state);
    } else if (button == c.Button3) {
        if (hasModifier(event)) hide.wHideOtherApplications(window);
    } else if (button == c.Button2) {
        toggleSelection(window);
    } else if (button == wheel_up) {
        shade.wShadeWindow(window);
    } else if (button == wheel_down) {
        shade.wUnshadeWindow(window);
    }
}

/// Or shades it. Another double click does the opposite.
fn enlarge(window: *Window, state: c_uint) void {
    if (preferences.double_click_fullscreen != 0) {
        if (state == 0) toggleMaximized(window, directions_zig.vertical | directions_zig.horizontal);
        return;
    }
    if (state == 0 and !hasAttribute(window, "no_shadeable")) {
        if (window.flags.shaded) shade.wUnshadeWindow(window) else shade.wShadeWindow(window);
    }
    var directions: c_int = 0;
    if (state & c.ControlMask != 0) directions |= directions_zig.vertical;
    if (state & c.ShiftMask != 0) {
        directions |= directions_zig.horizontal;
        if (state & c.ControlMask == 0) toggleSelection(window);
    }
    if (directions != 0 and common.isResizable(window)) toggleMaximized(window, directions);
}

fn toggleMaximized(window: *Window, directions: c_int) void {
    const wanted = directions ^ window.flags.maximized;
    if (wanted != 0) maximize.wMaximizeWindow(window, wanted, xinerama.wGetHeadForWindow(window)) else maximize.wUnmaximizeWindow(window);
}

/// Inside of the window, with a modifier or because it does not have the focus.
pub fn pressed(object: [*c]objects.Object, event_: [*c]events.Event) callconv(.c) void {
    const window = windowOf(object.*.parent);
    const event: *events.Event = event_;
    begin(window, event);
    const button = event.button;
    const is_wheel = button == c.Button4 or button == c.Button5;
    const with_control = event.state & c.ControlMask != 0;
    if ((preferences.mouse_wheel_focus != 0 or !is_wheel) and !with_control and !hasAttribute(window, "no_focusable")) {
        focus.wSetFocusTo(window.screen_ptr, window);
    }
    if (button == c.Button1) stacking.wRaiseFrame(window.frame.*.core);

    const step: Step = .of(window);
    const direction: c_int = if (button == c.Button4) -1 else 1;
    if (with_control and is_wheel) resizeBy(window, direction *% step.width, 0);
    if (!hasModifier(event)) return;

    if (input.wGrabPointer(window.client_win, c.False, input.drag_events, cursors.shapes.normal) == 0) return;
    if (is_wheel) {
        resizeBy(window, 0, direction *% step.height);
    } else if (button == c.Button3) {
        resizewindow.wMouseResizeWindow(window, event);
    } else if (button == c.Button1 or button == c.Button2) {
        _ = movewindow.wMouseMoveWindow(window, event);
    }
    input.wUngrabPointer();
}

/// How much the mouse wheel changes: at least as much as the user wants, in the steps of
/// the program.
const Step = struct {
    width: c_int = 0,
    height: c_int = 0,

    fn of(window: *const Window) Step {
        const wanted = preferences.resize_increment;
        var step: Step = .{};
        if (@as(?*const c.XSizeHints, window.normal_hints)) |hints| {
            step = .{ .width = roundUp(wanted, hints.width_inc), .height = roundUp(wanted, hints.height_inc) };
        }
        return if (isSmall(step.width) and isSmall(step.height)) .{ .width = wanted, .height = wanted } else step;
    }

    fn roundUp(wanted: c_int, step: c_int) c_int {
        return step *% @divTrunc(wanted +% step -% 1, step);
    }

    fn isSmall(length: c_int) bool {
        return length == 0 or length == 1;
    }
};

fn resizeBy(window: *Window, dw: c_int, dh: c_int) void {
    // Our own dialogs have no size hints
    if (!common.isResizable(window)) return;
    var width = window.client.width +% @as(c_uint, @bitCast(dw));
    var height = window.client.height +% @as(c_uint, @bitCast(dh));
    windowplace.wWindowConstrainSize(window, &width, &height);
    windowplace.wWindowConfigure(window, window.frame_x, window.frame_y, @bitCast(width), @bitCast(height));
}

// The buttons in the title bar

fn isMouseButton(event: *const events.Event) bool {
    return event.button >= c.Button1 and event.button <= c.Button3;
}

fn askToClose(window: *const Window) void {
    x11_client.wClientSendProtocol(window, global.atom.wm.delete_window, global.timestamp.last_event);
}

pub fn closeClicked(_: [*c]Core, data: ?*anyopaque, event_: [*c]events.Event) callconv(.c) void {
    const window = windowOf(data);
    const event: *events.Event = event_;
    begin(window, event);
    if (!isMouseButton(event)) return;
    if (event.state & c.ControlMask != 0) {
        x11_client.wClientKill(window);
    } else if (window.protocols.DELETE_WINDOW and event.state == 0) {
        askToClose(window);
    }
}

pub fn closeDoubleClicked(_: [*c]Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void {
    const window = windowOf(data);
    winmenu.CloseWindowMenu(window.screen_ptr);
    if (!isMouseButton(event)) return;
    if (window.protocols.DELETE_WINDOW) askToClose(window) else x11_client.wClientKill(window);
}

pub fn miniaturizeClicked(_: [*c]Core, data: ?*anyopaque, event_: [*c]events.Event) callconv(.c) void {
    const window = windowOf(data);
    const event: *events.Event = event_;
    begin(window, event);
    if (!isMouseButton(event)) return;
    if (window.protocols.MINIATURIZE_WINDOW and event.state == 0) {
        x11_client.wClientSendProtocol(window, global.atom.gnustep.wm_miniaturize_window, global.timestamp.last_event);
    } else if (event.state & c.ControlMask != 0 or event.button == c.Button3) {
        const application = objects.wApplicationOf(window.main_window);
        if (application != null and !hasAttribute(window, "no_appicon")) hide.wHideApplication(application);
    } else if (event.state == 0) {
        miniaturize.wIconifyWindow(window);
    }
}

/// The next layout of the keyboard, or the one before if there is no other.
pub fn languageClicked(_: [*c]Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void {
    const window = windowOf(data);
    const frame: *framewin.Frame = window.frame;
    const button = event.*.button;
    if (button != c.Button1 and button != c.Button3) return;

    const old = frame.languagemode;
    const next = keyboard.wNextLanguage(old);
    frame.languagemode = if (next >= 0) next else frame.last_languagemode;
    frame.last_languagemode = old;
    keyboard.wUseLanguage(frame.languagemode);
    keyboard.wLanguageLabel(frame.languagemode, &frame.language_label);

    focus.wSetFocusTo(frame.screen_ptr, window);
    framepaint.wFrameWindowPaint(frame);
    if (button == c.Button1) stacking.wRaiseFrame(frame.core);
}
