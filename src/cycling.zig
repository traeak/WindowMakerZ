//! Going from window to window with the keyboard, like Alt+Tab. As long as the modifier
//! is down, the switch panel shows the windows.

const common = @import("common.zig");
const cores = @import("x11/window.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const global = @import("global.zig");
const input = @import("x11/input.zig");
const keybindings = @import("keybindings.zig");
const keyboard = @import("x11/keyboard.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const stacking = @import("stacking.zig");
const startup = @import("startup.zig");
const switchpanel = @import("switchpanel.zig");
const windowfocus = @import("windowfocus.zig");
const windowlevels = @import("windowlevels.zig");
const windows = @import("window.zig");
const c = common.c;

const Panel = switchpanel.Panel;
const Window = windows.Window;

const Cycle = struct {
    screen: *screens.Screen,
    /// Null if it has no windows. The user can make it invisible, but it exists then.
    /// Without it there is nothing to choose, and none of the functions below are called.
    panel: ?*Panel,
    /// Only windows of the same application.
    class_only: bool,
    /// The key that started it.
    binding: keybindings.Shortcut,
    focused: *Window,
    /// Gets the focus at the end.
    chosen: ?*Window,

    fn choose(cycle: *Cycle, window: ?*Window, raise: bool) void {
        cycle.chosen = window;
        const new = window orelse return;
        // The focused window may be above one that has the whole screen
        if (cycle.focused.flags.fullscreen) stacking.ChangeStackingLevel(cycle.focused.frame.?.core, windowlevels.normal);
        windowfocus.wWindowFocus(new, cycle.focused);
        cycle.focused = new;
        if (preferences.circ_raise == 0) return;
        stacking.CommitStacking(cycle.screen);
        if (raise) cycle.raiseForNow(new);
    }

    /// Without a change of the stacking order.
    fn raiseForNow(cycle: *const Cycle, window: *const Window) void {
        const panel_window = switchpanel.wSwitchPanelGetWindow(cycle.panel.?);
        if (!window.flags.mapped and !window.flags.shaded) return;
        if (panel_window != c.None) {
            cores.wCorePlaceUnderWindow(window.frame.?.core, panel_window);
        } else {
            cores.wCoreRaise(window.frame.?.core);
        }
    }

    fn step(cycle: *Cycle, back: bool, by_arrow: bool, by_group_key: bool) void {
        const window = switchpanel.wSwitchPanelSelectNext(
            cycle.panel.?,
            @intFromBool(back),
            @intFromBool(!by_arrow),
            @intFromBool(!cycle.class_only and by_group_key),
        );
        cycle.choose(window, true);
    }

    fn handle(cycle: *Cycle, event: *events.Event) Outcome {
        switch (event.type) {
            c.KeyPress => return cycle.pressed(event),
            c.KeyRelease => return cycle.released(event.keycode),
            c.EnterNotify => {},
            // If it stays in the queue, its release is gone when somebody looks at it
            c.ButtonPress => if (event.window != switchpanel.wSwitchPanelGetWindow(cycle.panel.?)) return .not_ours,
            c.LeaveNotify, c.MotionNotify, c.ButtonRelease => {
                const window: *Window = switchpanel.wSwitchPanelHandleEvent(cycle.panel.?, event) orelse return .go_on;
                cycle.choose(window, true);
                if (event.type == c.ButtonRelease) return .done;
            },
            else => events.wHandleEvent(event),
        }
        return .go_on;
    }

    fn pressed(cycle: *Cycle, event: *const events.Event) Outcome {
        const code = event.keycode;
        const right = code == keyboard.wKeycodeOf(c.XK_Right);
        const left = code == keyboard.wKeycodeOf(c.XK_Left);
        const next_in_group = isKey(keybindings.group_next, event);
        const previous_in_group = isKey(keybindings.group_previous, event);
        if (isKey(keybindings.focus_next, event) or next_in_group or right) {
            cycle.step(false, right, next_in_group);
        } else if (isKey(keybindings.focus_previous, event) or previous_in_group or left) {
            cycle.step(true, left, previous_in_group);
        } else if (code == keyboard.wKeycodeOf(c.XK_Home)) {
            cycle.choose(switchpanel.wSwitchPanelSelectFirst(cycle.panel.?, c.False), true);
        } else if (code == keyboard.wKeycodeOf(c.XK_End)) {
            cycle.choose(switchpanel.wSwitchPanelSelectFirst(cycle.panel.?, c.True), true);
        } else if (code == keyboard.wKeycodeOf(c.XK_Escape)) {
            // The first one is where it started
            cycle.choose(switchpanel.wSwitchPanelSelectFirst(cycle.panel.?, c.False), false);
            return .canceled;
        } else if (code == keyboard.wKeycodeOf(c.XK_Return)) {
            return .done;
        } else if (!isShift(code)) {
            return .not_ours;
        }
        return .go_on;
    }

    fn released(cycle: *const Cycle, code: c_uint) Outcome {
        if (isShift(code) and preferences.strict_windoze_cycle != 0) return .go_on;
        for ([_]c.KeySym{ c.XK_Left, c.XK_Right, c.XK_Home, c.XK_End }) |key| {
            if (code == keyboard.wKeycodeOf(key)) return .go_on;
        }
        return if (code == cycle.binding.first.code) .go_on else .done;
    }
};

const Outcome = enum {
    go_on,
    done,
    canceled,
    /// Done, and the key or the click is for somebody else.
    not_ours,
};

fn isKey(command: usize, event: *const events.Event) bool {
    // Without Caps Lock and the like
    const modifiers = event.state & global.shortcut.modifiers_mask;
    const binding = &keybindings.bindings[command];
    return binding.first.code == event.keycode and binding.first.modifiers == modifiers;
}

fn isShift(code: c_uint) bool {
    return code == keyboard.wKeycodeOf(c.XK_Shift_L) or code == keyboard.wKeycodeOf(c.XK_Shift_R);
}

/// `window` is the one that has the focus. Returns when the user has chosen another one.
pub fn StartWindozeCycle(window: ?*Window, start: *const events.Event, next: c.Bool, class_only: c.Bool) void {
    const first = window orelse return;
    const screen: *screens.Screen = startup.wScreenForRootWindow(start.root) orelse first.screen_ptr;
    const forward = next != 0;
    const command: usize = if (class_only != 0)
        (if (forward) keybindings.group_next else keybindings.group_previous)
    else
        (if (forward) keybindings.focus_next else keybindings.focus_previous);
    const binding = keybindings.bindings[command];

    const has_modifier = binding.first.modifiers != 0;
    if (has_modifier) input.wGrabKeyboard(screen.root_win, c.False);
    screen.flags.doing_alt_tab = true;

    var cycle: Cycle = .{
        .screen = screen,
        .panel = switchpanel.wInitSwitchPanel(screen, first, class_only),
        .class_only = class_only != 0,
        .binding = binding,
        .focused = first,
        .chosen = if (first.frame.?.workspace == screen.current_workspace) first else null,
    };
    if (cycle.panel) |panel| {
        cycle.choose(if (first.flags.mapped and preferences.panel_only_open == 0)
            switchpanel.wSwitchPanelSelectNext(panel, @intFromBool(!forward), c.True, c.False)
        else
            switchpanel.wSwitchPanelSelectFirst(panel, c.False), true);
    }

    var event: events.Event = undefined;
    var outcome: Outcome = .go_on;
    while (has_modifier and outcome == .go_on) {
        events.wWaitForEvent(c.KeyPressMask | c.KeyReleaseMask | c.ExposureMask |
            c.PointerMotionMask | c.ButtonPressMask | c.ButtonReleaseMask | c.EnterWindowMask, &event);
        outcome = if (cycle.panel == null) .done else cycle.handle(&event);
    }

    if (has_modifier) input.wUngrabKeyboard();
    if (cycle.panel) |panel| switchpanel.wSwitchPanelDestroy(panel);

    if (outcome != .canceled) if (cycle.chosen) |chosen| {
        stacking.wRaiseFrame(chosen.frame.?.core);
        stacking.CommitStacking(screen);
        if (chosen.flags.mapped or focus.wMakeWindowVisible(chosen)) focus.wSetFocusTo(screen, chosen);
    };
    screen.flags.doing_alt_tab = false;
    if (outcome == .not_ours) events.wHandleEvent(&event);
}
