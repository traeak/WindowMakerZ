//! What happens after a key that is a shortcut. A shortcut can be a sequence of keys. All of
//! them are in the tree of keytree.zig.

const std = @import("std");
const common = @import("common.zig");
const dialogwindow = @import("dialogwindow.zig");
const events = @import("x11/events.zig");
const framepaint = @import("framepaint.zig");
const global = @import("global.zig");
const input = @import("x11/input.zig");
const keybindings = @import("keybindings.zig");
const keyboard = @import("x11/keyboard.zig");
const timers = @import("timers.zig");
const plist = @import("plist.zig");
const settings = @import("settings.zig");
const c = common.c;
const keycommands = @import("keycommands.zig");
const keytree = @import("keytree.zig");
const marks = @import("marks.zig");
const menus = @import("menu.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const startup = @import("startup.zig");
const windows = @import("window.zig");

const shortcut = &global.shortcut;

pub fn pressed(event: *events.Event) void {
    // The pointer may be on a screen that is not ours, but the key is for us
    const screen: *screens.Screen = startup.wScreenForRootWindow(event.root) orelse startup.wScreenForWindow(event.window) orelse return;
    // Without CapsLock and the like
    const modifiers = event.state & shortcut.modifiers_mask;
    if (screen.flags.mark_capture_mode != marks.purpose.none) return marks.keyPressed(screen, event, modifiers);

    const code: c.KeyCode = @truncate(event.keycode);
    if (@as(?*keytree.Node, shortcut.curpos)) |position| {
        const cancel = keybindings.bindings[keybindings.keychain_cancel];
        if (event.keycode == cancel.keycode and modifiers == cancel.modifier) return leaveChain();
        const key = keytree.find(position.first_child, modifiers, code) orelse return leaveChain();
        if (key.first_child != null) {
            shortcut.curpos = key;
            startTimer();
            return;
        }
        // With a key that ends the sequence, it goes on after the action if there are others
        const parent: *keytree.Node = key.parent;
        const stays = cancel.keycode != 0 and parent.first_child.*.next_sibling != null;
        if (stays) {
            shortcut.curpos = parent;
            startTimer();
        } else leaveChain();
        run(key, screen, event, if (stays) parent else null);
    } else {
        const key = keytree.find(keytree.tree, modifiers, code) orelse return giveToDialog(screen, event);
        if (key.first_child != null) {
            shortcut.curpos = key;
            grabForChain(screen);
            startTimer();
        } else run(key, screen, event, null);
    }
}

/// Does everything that has this shortcut.
fn run(key: *const keytree.Node, screen: *screens.Screen, event: *events.Event, position: ?*keytree.Node) void {
    var window: ?*windows.Window = screen.focused_window;
    const version = shortcut.tree_version;
    var next: ?*keytree.Action = key.actions;
    while (next) |action| : (next = action.next) {
        if (action.type == .menu) {
            const entry: *menus.Entry = @ptrCast(@alignCast(action.u.menu.entry));
            entry.callback.?(@ptrCast(@alignCast(action.u.menu.menu)), entry);
        } else {
            keycommands.run(action.u.wkbd_idx, screen, window, event);
        }

        // The menu was read again, and the actions and the position are gone
        if (version != shortcut.tree_version) return;
        // The window may be gone too
        if (window) |focused| if (windows.wWindowIsThere(screen, focused) == 0) {
            window = null;
        };
    }

    // An action that used the keyboard does not have it anymore. We still wait for the next key
    if (position != null and shortcut.curpos == position and input.wKeyboardGrabs != chain_grab) grabForChain(screen);
}

var depth: u8 = 0;

/// Keys for a dialog can get here, and it can send them back.
fn giveToDialog(screen: *screens.Screen, event: *events.Event) void {
    if (depth > 10) return common.warning(@src(), "problem with key event processing code", .{});
    const window: *windows.Window = screen.focused_window orelse return;
    if (!window.flags.internal_window) return;
    depth += 1;
    defer depth -= 1;
    _ = dialogwindow.wDialogHandleKey(window, event);
}

// Sequences. While we wait for the next key we have the keyboard, so that no program gets it.

/// The value of wKeyboardGrabs when we grabbed it.
var chain_grab: c_uint = 0;

fn grabForChain(screen: *screens.Screen) void {
    input.wGrabKeyboard(screen.root_win, c.False);
    chain_grab = input.wKeyboardGrabs;
}

fn leaveChain() void {
    timers.stop(&shortcut.chain_timer);
    input.wUngrabKeyboard();
    shortcut.curpos = null;
}

/// An action may have grabbed the keyboard for itself, like a menu.
fn forgetChain() void {
    if (input.wKeyboardGrabs == chain_grab) input.wUngrabKeyboard();
    shortcut.curpos = null;
}

/// The keys that were pressed so far count no more.
pub fn wCancelKeyChain() void {
    if (shortcut.curpos == null) return;
    timers.stop(&shortcut.chain_timer);
    forgetChain();
}

/// The user may have changed their mind.
fn startTimer() void {
    if (preferences.keychain_timeout_delay <= 0) return;
    timers.stop(&shortcut.chain_timer);
    shortcut.chain_timer = timers.start(preferences.keychain_timeout_delay, shortcut, timedOut);
}

fn timedOut(_: @TypeOf(shortcut)) void {
    forgetChain();
    shortcut.chain_timer = 0;
}

// The keyboard itself

/// The keys may have other codes now.
pub fn keyboardChanged() void {
    for (0..@intCast(global.screen_count)) |i| {
        settings.readShortcuts(startup.wScreenWithNumber(@intCast(i)).?, plist.of(global.domain.wmaker.*.dictionary));
    }
}

/// The user has chosen another language, which belongs to the window from now on.
pub fn languageChanged() void {
    for (0..@intCast(global.screen_count)) |i| {
        const screen: *screens.Screen = startup.wScreenWithNumber(@intCast(i)).?;
        const window: *windows.Window = screen.focused_window orelse continue;
        if (!window.flags.focused) continue;
        const frame = window.frame;
        const language = keyboard.wLanguage();
        if (frame.*.languagemode != language) {
            frame.*.last_languagemode = frame.*.languagemode;
            frame.*.languagemode = language;
            keyboard.wLanguageLabel(language, &frame.*.language_label);
        }
        if (@hasDecl(c, "XKB_BUTTON_HINT")) if (frame.*.language_button != null) framepaint.wFrameWindowPaint(frame);
    }
}
