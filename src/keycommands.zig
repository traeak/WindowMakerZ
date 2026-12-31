//! What the shortcuts of the settings do, for example MiniaturizeKey.

const common = @import("common.zig");
const cycling = @import("cycling.zig");
const Directions = @import("directions.zig").Directions;
const windowlist = @import("windowlist.zig");
const keyboardmove = @import("keyboardmove.zig");
const selectwindows = @import("selectwindows.zig");
const focus = @import("focus.zig");
const hide = @import("hide.zig");
const input = @import("x11/input.zig");
const keyboard = @import("x11/keyboard.zig");
const main = @import("main.zig");
const maximize = @import("maximize.zig");
const c = common.c;
const gpa = common.gpa;
const hasAttribute = common.hasAttribute;
const isMovable = common.isMovable;
const isResizable = common.isResizable;
const marks = @import("marks.zig");
const miniaturize = @import("miniaturize.zig");
const rootmenu = @import("rootmenu.zig");
const shade = @import("shade.zig");
const stacking = @import("stacking.zig");
const switchmenu = @import("switchmenu.zig");
const winmenu = @import("winmenu.zig");
const workspacemap = @import("workspacemap.zig");
const x11_client = @import("x11/client.zig");
const xinerama = @import("xinerama.zig");
const commands = @import("commands.zig");
const docks = @import("dock.zig");
const events = @import("x11/events.zig");
const global = @import("global.zig");
const keybindings = @import("keybindings.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const screenshot = @import("screenshot.zig");
const startup = @import("startup.zig");
const window_zig = @import("window.zig");
const windowlevels = @import("windowlevels.zig");
const windowplace = @import("windowplace.zig");
const workspaces = @import("workspace.zig");
const workspacesets = @import("workspacesets.zig");
const applications = @import("application.zig");
const cores = @import("x11/window.zig");
const geometry = @import("geometry.zig");
const screens = @import("screen.zig");

/// The window is the one that had the focus when the key was pressed. Most commands are only
/// for a window that has it and is visible.
pub fn run(command: c_int, screen: *screens.Screen, window: ?*window_zig.Window, event: *events.Event) void {
    if (window) |focused| if (isShown(focused) and focused.flags.focused and forFocused(command, screen, focused, event)) return;
    if (window) |any| if (forWindow(command, screen, any)) return;
    switch (command) {
        keybindings.root_menu => if (!isFullscreen(screen)) {
            const middle = middleOfMonitor(screen);
            rootmenu.OpenRootMenu(screen, middle.x, middle.y, true);
        },
        keybindings.window_list => if (!isFullscreen(screen)) {
            const middle = middleOfMonitor(screen);
            switchmenu.OpenSwitchMenu(screen, middle.x, middle.y, true);
        },
        keybindings.minimize_all => {
            winmenu.CloseWindowMenu(screen);
            hide.miniaturizeAll(screen);
        },
        keybindings.raise_or_lower => {
            // Not the one that has the focus
            var under: c.Window = undefined;
            if (!input.wQueryPointer(screen, &under, null, null, null)) return;
            if (window_zig.wWindowFor(under)) |found| stacking.wRaiseLowerFrame(found.frame.?.core);
        },
        keybindings.workspace_map => if (preferences.enable_workspace_pager) workspacemap.StartWorkspaceMap(screen),
        keybindings.focus_next => cycling.StartWindozeCycle(window, event, true, false),
        keybindings.focus_previous => cycling.StartWindozeCycle(window, event, false, false),
        keybindings.group_next => cycling.StartWindozeCycle(window, event, true, true),
        keybindings.group_previous => cycling.StartWindozeCycle(window, event, false, true),
        keybindings.focus_left => focus.toDirection(screen, .left),
        keybindings.focus_right => focus.toDirection(screen, .right),
        keybindings.focus_up => focus.toDirection(screen, .up),
        keybindings.focus_down => focus.toDirection(screen, .down),
        keybindings.workspace1...keybindings.workspace10 => {
            if (forKey(screen, command - keybindings.workspace1)) |number| workspaces.wWorkspaceChange(screen, number);
        },
        keybindings.next_workspace => workspaces.wWorkspaceRelativeChange(screen, 1),
        keybindings.previous_workspace => workspaces.wWorkspaceRelativeChange(screen, -1),
        keybindings.last_workspace => workspaces.wWorkspaceChange(screen, workspaces.last(screen)),
        keybindings.next_layer => if (hasNextLayer(screen)) {
            if (upTo(screen, position(screen) + workspaces.layer)) |number| workspaces.wWorkspaceChange(screen, number);
        },
        keybindings.previous_layer => if (inOtherLayer(screen, -workspaces.layer)) |number| workspaces.wWorkspaceChange(screen, number),
        keybindings.window1...keybindings.window10 => windowShortcut(screen, window, @intCast(command - keybindings.window1)),
        keybindings.switch_screen => pointToNextMonitor(screen),
        keybindings.run => commands.ExecuteInputCommand(screen, common.tr("exec %A(Run, Type command:)")),
        // Never without a question
        keybindings.exit => commands.ExecuteExitCommand(screen, 0),
        keybindings.print_screen => screenshot.ScreenCapture(screen, screenshot.subject.screen),
        keybindings.print_window => screenshot.ScreenCapture(screen, screenshot.subject.window),
        keybindings.print_part => screenshot.ScreenCapture(screen, screenshot.subject.part),
        keybindings.raise_or_lower_clip => if (!preferences.flags.noclip) {
            docks.wDockRaiseLower(docks.currentClip(screen).?);
        },
        keybindings.raise_or_lower_dock => if (!preferences.flags.nodock) docks.wDockRaiseLower(screen.dock.?),
        keybindings.mark_bring => marks.wait(screen, .bring),
        keybindings.mark_jump => marks.wait(screen, .jump),
        else => if (@hasDecl(c, "KEEP_XKB_LOCK_STATUS")) {
            if (command == keybindings.toggle_language) toggleLanguage(screen);
        },
    }
}

fn isShown(window: *const window_zig.Window) bool {
    return !window.flags.miniaturized and (window.flags.mapped or window.flags.shaded);
}

fn isFullscreen(screen: *const screens.Screen) bool {
    const window: *const window_zig.Window = screen.focused_window orelse return false;
    return window.flags.fullscreen;
}

/// Returns whether it is a command for the window that has the focus.
fn forFocused(command: c_int, screen: *screens.Screen, window: *window_zig.Window, event: *const events.Event) bool {
    if (maximizing(command)) |wanted| {
        if (!isResizable(window)) return true;
        winmenu.CloseWindowMenu(screen);
        maximize.handleMaximize(window, wanted.directions, .keyboard);
        if (wanted.moves_pointer) focus.movePointerTo(window);
        return true;
    }
    const core = window.frame.?.core;
    switch (command) {
        keybindings.window_menu => winmenu.OpenWindowMenu(window, window.frame_x, window.frame_y + window.frame.?.top_width, true),
        keybindings.miniaturize => if (!hasAttribute(window, "no_miniaturizable")) {
            winmenu.CloseWindowMenu(screen);
            if (window.protocols.MINIATURIZE_WINDOW) {
                x11_client.wClientSendProtocol(window, global.atom.gnustep.wm_miniaturize_window, event.time);
            } else miniaturize.wIconifyWindow(window);
        },
        keybindings.hide => {
            const application: ?*applications.Application = objects.wApplicationOf(window.main_window);
            winmenu.CloseWindowMenu(screen);
            if (application) |known| if (!hasAttribute(known.main_window_desc, "no_appicon")) hide.wHideApplication(known);
        },
        keybindings.hide_others => {
            winmenu.CloseWindowMenu(screen);
            hide.wHideOtherApplications(window);
        },
        keybindings.keep_on_top => toggleLevel(screen, core, windowlevels.floating),
        keybindings.keep_at_bottom => toggleLevel(screen, core, windowlevels.sunken),
        keybindings.omnipresent => {
            winmenu.CloseWindowMenu(screen);
            window_zig.wWindowSetOmnipresent(window, !window.flags.omnipresent);
        },
        keybindings.raise => {
            winmenu.CloseWindowMenu(screen);
            stacking.wRaiseFrame(core);
        },
        keybindings.lower => {
            winmenu.CloseWindowMenu(screen);
            stacking.wLowerFrame(core);
        },
        keybindings.shade => if (!hasAttribute(window, "no_shadeable")) {
            if (window.flags.shaded) shade.wUnshadeWindow(window) else shade.wShadeWindow(window);
        },
        keybindings.move_resize => if (isResizable(window) or isMovable(window)) {
            winmenu.CloseWindowMenu(screen);
            keyboardmove.run(window);
        },
        keybindings.close => if (!hasAttribute(window, "no_closable")) {
            winmenu.CloseWindowMenu(screen);
            if (window.protocols.DELETE_WINDOW) x11_client.wClientSendProtocol(window, global.atom.wm.delete_window, event.time);
        },
        keybindings.select => toggleSelected(window),
        keybindings.relaunch => _ = main.RelaunchWindow(window),
        keybindings.mark_set => marks.wait(screen, .set),
        keybindings.mark_unset => if (window.mark_key_label != null) window_zig.wWindowUnsetMark(window),
        keybindings.mark_swap => marks.wait(screen, .swap),
        else => return false,
    }
    return true;
}

const Maximizing = struct { directions: Directions, moves_pointer: bool = true };

fn maximizing(command: c_int) ?Maximizing {
    return switch (command) {
        keybindings.maximize => .{ .directions = .both, .moves_pointer = false },
        keybindings.maximize_vertically => .{ .directions = .{ .vertical = true }, .moves_pointer = false },
        keybindings.maximize_horizontally => .{ .directions = .{ .horizontal = true } },
        keybindings.central => .{ .directions = .{ .central = true } },
        keybindings.maximize_left => .{ .directions = .{ .vertical = true, .left = true } },
        keybindings.maximize_right => .{ .directions = .{ .vertical = true, .right = true } },
        keybindings.maximize_top => .{ .directions = .{ .horizontal = true, .top = true } },
        keybindings.maximize_bottom => .{ .directions = .{ .horizontal = true, .bottom = true } },
        keybindings.maximize_top_left => .{ .directions = .{ .left = true, .top = true } },
        keybindings.maximize_top_right => .{ .directions = .{ .right = true, .top = true } },
        keybindings.maximize_bottom_left => .{ .directions = .{ .left = true, .bottom = true } },
        keybindings.maximize_bottom_right => .{ .directions = .{ .right = true, .bottom = true } },
        keybindings.maximus => .{ .directions = .{ .maximus = true }, .moves_pointer = false },
        else => null,
    };
}

fn toggleLevel(screen: *screens.Screen, core: *cores.Core, level: c_int) void {
    winmenu.CloseWindowMenu(screen);
    stacking.ChangeStackingLevel(core, if (core.stacking.?.window_level != level) level else windowlevels.normal);
}

fn toggleSelected(window: *window_zig.Window) void {
    focus.wSelectWindow(window, !window.flags.selected);
}

/// Returns whether it is a command for a window that had the focus, also if it is not
/// visible now.
fn forWindow(command: c_int, screen: *screens.Screen, window: *window_zig.Window) bool {
    switch (command) {
        keybindings.move_workspace1...keybindings.move_workspace10 => {
            if (forKey(screen, command - keybindings.move_workspace1)) |number| windowplace.wWindowChangeWorkspace(window, number);
        },
        keybindings.move_next_workspace => windowplace.wWindowChangeWorkspaceRelative(window, 1),
        keybindings.move_previous_workspace => windowplace.wWindowChangeWorkspaceRelative(window, -1),
        keybindings.move_last_workspace => windowplace.wWindowChangeWorkspace(window, workspaces.last(screen)),
        keybindings.move_next_layer => if (inOtherLayer(screen, workspaces.layer)) |number| windowplace.wWindowChangeWorkspace(window, number),
        keybindings.move_previous_layer => if (inOtherLayer(screen, -workspaces.layer)) |number| windowplace.wWindowChangeWorkspace(window, number),
        keybindings.move_12_to_6_head => maximize.moveToNextMonitor(window, .clockwise),
        keybindings.move_6_to_12_head => maximize.moveToNextMonitor(window, .counterclockwise),
        else => return false,
    }
    return true;
}

// The workspaces of the user

fn position(screen: *const screens.Screen) c_int {
    return workspaces.positionOf(screen, workspaces.active(screen));
}

/// Where its layer begins.
fn layerStart(screen: *const screens.Screen) c_int {
    return @divTrunc(position(screen), workspaces.layer) * workspaces.layer;
}

/// In the layer where the user is.
fn forKey(screen: *screens.Screen, key: c_int) ?c_int {
    return upTo(screen, layerStart(screen) + key);
}

/// Those that are missing are made if the settings allow it.
fn upTo(screen: *screens.Screen, wanted: c_int) ?c_int {
    const current = workspaces.active(screen);
    return if (preferences.ws_advance) workspaces.makeUpTo(screen, current, wanted) else workspaces.atPosition(screen, current, wanted);
}

fn hasNextLayer(screen: *const screens.Screen) bool {
    return layerStart(screen) + workspaces.layer < workspaces.countOf(screen, workspaces.active(screen));
}

fn inOtherLayer(screen: *const screens.Screen, amount: c_int) ?c_int {
    return workspaces.atPosition(screen, workspaces.active(screen), position(screen) + amount);
}

/// The first time it gives the shortcut to the windows, and after that it brings them back.
fn windowShortcut(screen: *screens.Screen, maybe: ?*window_zig.Window, number: usize) void {
    const windows = &screen.shortcutWindows[number];
    if (windows.* != null) return showWindows(screen, windows);

    const window = maybe orelse return;
    const has_selection = screen.selected_windows != null and window.flags.selected;
    if (isShown(window) and window.flags.focused) {
        if (has_selection) {
            windowlist.set(windows, windowlist.windows(screen.selected_windows));
        } else windowlist.add(windows, window);
        // Shows the user that it worked
        for (0..2) |i| {
            if (i > 0) common.sleep(3000);
            toggleSelected(window);
            events.wSendRequests();
        }
    } else if (has_selection and windowlist.windows(screen.selected_windows).len != 0) {
        windowlist.set(windows, windowlist.windows(screen.selected_windows));
    }
}

fn showWindows(screen: *screens.Screen, windows: *windowlist.Handle) void {
    // Windows that go away meanwhile are taken out of the other one, which may be gone too
    const list = gpa.dupe(*window_zig.Window, windowlist.windows(windows.*)) catch common.oom();
    defer gpa.free(list);
    const several = list.len > 1;

    selectwindows.unselectAll(screen);
    const workspace = workspaces.active(screen);
    var i = list.len;
    while (i > 0) {
        i -= 1;
        const window = list[i];
        if (!window_zig.wWindowIsThere(screen, window)) continue;
        if (several) windowplace.wWindowChangeWorkspace(window, workspace);
        if (focus.wMakeWindowVisible(window) and several) focus.wSelectWindow(window, true);
    }

    // The next time another one gets the focus
    windowlist.rotate(windows.*);
}

const Point = struct { x: c_int, y: c_int };

fn middleOf(rect: geometry.Rect) Point {
    return .{
        .x = rect.pos.x + @as(c_int, @intCast(rect.size.width / 2)),
        .y = rect.pos.y + @as(c_int, @intCast(rect.size.height / 2)),
    };
}

fn middleOfMonitor(screen: *screens.Screen) Point {
    return middleOf(xinerama.wGetRectForHead(screen, xinerama.wGetHeadForPointerLocation(screen)));
}

/// The monitors of all screens, one after the other.
fn pointToNextMonitor(screen: *screens.Screen) void {
    var total: c_int = 0;
    var current: c_int = 0;
    for (0..@intCast(global.screen_count)) |i| {
        const other: *screens.Screen = startup.wScreenWithNumber(@intCast(i)).?;
        const count = xinerama.wXineramaHeads(other);
        if (other == screen) {
            const head = xinerama.wGetHeadForPointerLocation(screen);
            current = total + if (head >= 0 and head < count) head else 0;
        }
        total += count;
    }
    if (total <= 1) return;

    var next = @rem(current + 1, total);
    for (0..@intCast(global.screen_count)) |i| {
        const other: *screens.Screen = startup.wScreenWithNumber(@intCast(i)).?;
        const count = xinerama.wXineramaHeads(other);
        if (next < count) {
            const middle = middleOf(xinerama.wGetRectForHead(other, next));
            input.wWarpPointer(other, middle.x, middle.y);
            workspacesets.userIsAt(other, middle.x, middle.y);
            events.wSendRequests();
            return;
        }
        next -= count;
    }
}

/// Goes back to the language that the window had before.
fn toggleLanguage(screen: *screens.Screen) void {
    if (!preferences.modelock) return;
    const window: *window_zig.Window = screen.focused_window orelse return;
    const flags = &window.flags;
    const frame = window.frame.?;
    if (!flags.mapped or flags.miniaturized or flags.hidden or !workspaces.isOnVisible(window)) return;
    const language = keyboard.wLanguage();
    frame.languagemode = frame.last_languagemode;
    frame.last_languagemode = language;
    keyboard.wUseLanguage(frame.languagemode);
    keyboard.wLanguageLabel(frame.languagemode, &frame.language_label);
}
