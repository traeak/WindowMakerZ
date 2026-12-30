//! Windows can have a mark, which is a key. After the shortcut for a mark, the next key
//! says which one.

const std = @import("std");
const common = @import("common.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const input = @import("x11/input.zig");
const keybindings = @import("keybindings.zig");
const keyboard = @import("x11/keyboard.zig");
const c = common.c;
const keys = @import("keys.zig");
const screens = @import("screen.zig");
const shortcuts = @import("shortcuts.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");

/// What the next key is for.
pub const purpose = struct {
    pub const none: c_int = 0;
    pub const set: c_int = 1;
    pub const bring: c_int = 2;
    pub const jump: c_int = 3;
    pub const swap: c_int = 4;
};

/// The next key is for the mark.
pub fn wait(screen: *screens.Screen, mode: u8) void {
    keys.wCancelKeyChain();
    screen.flags.mark_capture_mode = mode;
    input.wGrabKeyboard(screen.root_win, c.False);
}

pub fn keyPressed(screen: *screens.Screen, event: *events.Event, modifiers: c_uint) void {
    const mode = screen.flags.mark_capture_mode;
    const symbol = keyboard.wKeysymOfEvent(event);
    if (symbol == c.NoSymbol or c.IsModifierKey(symbol)) return;
    screen.flags.mark_capture_mode = purpose.none;
    input.wUngrabKeyboard();

    var buffer: [keybindings.text_size]u8 = undefined;
    const label = shortcuts.canonical(modifiers, symbol, &buffer) orelse "?";
    if (mode == purpose.set) return set(screen, event, modifiers, label);

    const marked = withMark(screen.focused_window, label) orelse {
        return common.warning(@src(), "window mark: no window labelled '%s'", .{label.ptr});
    };
    switch (mode) {
        purpose.bring => {
            if (marked.frame.?.workspace != screen.current_workspace) {
                windowplace.wWindowChangeWorkspace(marked, screen.current_workspace);
            }
            _ = focus.wMakeWindowVisible(marked);
        },
        purpose.jump => _ = focus.wMakeWindowVisible(marked),
        else => swap(screen, marked),
    }
}

/// The first one from this window on.
fn withMark(first: ?*windows.Window, label: [:0]const u8) ?*windows.Window {
    var next = first;
    while (next) |window| : (next = window.prev) {
        const mark: [*:0]const u8 = window.mark_key_label orelse continue;
        if (std.mem.eql(u8, std.mem.span(mark), label)) return window;
    }
    return null;
}

fn set(screen: *screens.Screen, event: *const events.Event, modifiers: c_uint, label: [:0]const u8) void {
    for (&keybindings.bindings) |binding| {
        if (binding.keycode != event.keycode or binding.modifier != modifiers) continue;
        return common.warning(@src(), "window mark: '%s' is already a wmaker binding, mark not assigned", .{label.ptr});
    }
    const window: *windows.Window = screen.focused_window orelse return;
    if (withMark(window.prev, label) != null) {
        return common.warning(@src(), "window mark: label '%s' is already used by another window, mark not assigned", .{label.ptr});
    }
    windows.wWindowSetMark(window, label.ptr);
}

/// The focused window and the other one change places, sizes and workspaces.
fn swap(screen: *screens.Screen, other: *windows.Window) void {
    const window: *windows.Window = screen.focused_window orelse return;
    if (window == other) return;
    // Our own dialogs have only one size
    if (window.flags.internal_window or other.flags.internal_window) return;
    const here: Place = .of(window);
    const there: Place = .of(other);

    // First the workspaces, because the size matters only for windows that are shown
    if (here.workspace != there.workspace) {
        windowplace.wWindowChangeWorkspace(window, there.workspace);
        windowplace.wWindowChangeWorkspace(other, here.workspace);
    }
    there.give(window);
    here.give(other);

    // The user stays with the window
    if (here.workspace != there.workspace) {
        workspaces.wWorkspaceChange(screen, there.workspace);
        if (windows.wWindowIsThere(screen, window) == 0) return;
    }
    focus.wSetFocusTo(screen, window);
}

const Place = struct {
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    workspace: c_int,

    fn of(window: *const windows.Window) Place {
        return .{
            .x = window.frame_x,
            .y = window.frame_y,
            .width = @bitCast(window.client.width),
            .height = @bitCast(window.client.height),
            .workspace = window.frame.?.workspace,
        };
    }

    fn give(place: Place, window: *windows.Window) void {
        windowplace.wWindowConfigure(window, place.x, place.y, place.width, place.height);
    }
};
