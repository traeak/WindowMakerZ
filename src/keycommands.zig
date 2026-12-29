//! What the shortcuts of the settings do, for example MiniaturizeKey.

const std = @import("std");
const common = @import("common.zig");
const cycling = @import("cycling.zig");
const directions = @import("directions.zig");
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
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const screenshot = @import("screenshot.zig");
const startup = @import("startup.zig");
const window_zig = @import("window.zig");
const windowplace = @import("windowplace.zig");
const workspaces = @import("workspace.zig");

/// The window is the one that had the focus when the key was pressed. Most commands are only
/// for a window that has it and is visible.
pub fn run(command: c_int, screen: *c.WScreen, window: ?*c.WWindow, event: *c.WEvent) void {
    if (window) |focused| if (isShown(focused) and focused.flags.focused and forFocused(command, screen, focused, event)) return;
    if (window) |any| if (forWindow(command, screen, any)) return;
    switch (command) {
        c.WKBD_ROOTMENU => if (!isFullscreen(screen)) {
            const middle = middleOfMonitor(screen);
            rootmenu.OpenRootMenu(screen, middle.x, middle.y, c.True);
        },
        c.WKBD_WINDOWLIST => if (!isFullscreen(screen)) {
            const middle = middleOfMonitor(screen);
            switchmenu.OpenSwitchMenu(screen, middle.x, middle.y, c.True);
        },
        c.WKBD_MINIMIZEALL => {
            winmenu.CloseWindowMenu(screen);
            hide.miniaturizeAll(screen);
        },
        c.WKBD_RAISELOWER => {
            // Not the one that has the focus
            var under: c.Window = undefined;
            if (input.wQueryPointer(screen, &under, null, null, null) == 0) return;
            if (window_zig.wWindowFor(under)) |found| stacking.wRaiseLowerFrame(found.frame.*.core);
        },
        c.WKBD_WORKSPACEMAP => if (preferences.enable_workspace_pager != 0) workspacemap.StartWorkspaceMap(screen),
        c.WKBD_FOCUSNEXT => cycling.StartWindozeCycle(window, event, c.True, c.False),
        c.WKBD_FOCUSPREV => cycling.StartWindozeCycle(window, event, c.False, c.False),
        c.WKBD_GROUPNEXT => cycling.StartWindozeCycle(window, event, c.True, c.True),
        c.WKBD_GROUPPREV => cycling.StartWindozeCycle(window, event, c.False, c.True),
        c.WKBD_FOCUSLEFT => focus.toDirection(screen, .left),
        c.WKBD_FOCUSRIGHT => focus.toDirection(screen, .right),
        c.WKBD_FOCUSUP => focus.toDirection(screen, .up),
        c.WKBD_FOCUSDOWN => focus.toDirection(screen, .down),
        c.WKBD_WORKSPACE1...c.WKBD_WORKSPACE10 => {
            const number = inThisLayer(screen, command - c.WKBD_WORKSPACE1);
            if (mayGoTo(screen, number)) workspaces.wWorkspaceChange(screen, number);
        },
        c.WKBD_NEXTWORKSPACE => workspaces.wWorkspaceRelativeChange(screen, 1),
        c.WKBD_PREVWORKSPACE => workspaces.wWorkspaceRelativeChange(screen, -1),
        c.WKBD_LASTWORKSPACE => workspaces.wWorkspaceChange(screen, screen.last_workspace),
        c.WKBD_NEXTWSLAYER => {
            const number = screen.current_workspace + layer;
            if (hasNextLayer(screen) and mayGoTo(screen, number)) workspaces.wWorkspaceChange(screen, number);
        },
        c.WKBD_PREVWSLAYER => if (screen.current_workspace >= layer) workspaces.wWorkspaceChange(screen, screen.current_workspace - layer),
        c.WKBD_WINDOW1...c.WKBD_WINDOW10 => windowShortcut(screen, window, @intCast(command - c.WKBD_WINDOW1)),
        c.WKBD_SWITCH_SCREEN => pointToNextMonitor(screen),
        c.WKBD_RUN => commands.ExecuteInputCommand(screen, common.tr("exec %A(Run, Type command:)")),
        // Never without a question
        c.WKBD_EXIT => commands.ExecuteExitCommand(screen, 0),
        c.WKBD_PRINTS => screenshot.ScreenCapture(screen, c.PRINT_SCREEN),
        c.WKBD_PRINTW => screenshot.ScreenCapture(screen, c.PRINT_WINDOW),
        c.WKBD_PRINTP => screenshot.ScreenCapture(screen, c.PRINT_PARTIAL),
        c.WKBD_CLIPRAISELOWER => if (!preferences.flags.noclip) {
            docks.wDockRaiseLower(screen.workspaces[@intCast(screen.current_workspace)].*.clip);
        },
        c.WKBD_DOCKRAISELOWER => if (!preferences.flags.nodock) docks.wDockRaiseLower(screen.dock),
        c.WKBD_MARK_BRING => marks.wait(screen, c.MARK_CAPTURE_BRING),
        c.WKBD_MARK_JUMP => marks.wait(screen, c.MARK_CAPTURE_JUMP),
        else => if (@hasDecl(c, "KEEP_XKB_LOCK_STATUS")) {
            if (command == c.WKBD_TOGGLE) toggleLanguage(screen);
        },
    }
}

fn isShown(window: *const c.WWindow) bool {
    return !window.flags.miniaturized and (window.flags.mapped or window.flags.shaded);
}

fn isFullscreen(screen: *const c.WScreen) bool {
    const window: *const c.WWindow = screen.focused_window orelse return false;
    return window.flags.fullscreen;
}

/// Returns whether it is a command for the window that has the focus.
fn forFocused(command: c_int, screen: *c.WScreen, window: *c.WWindow, event: *const c.WEvent) bool {
    if (maximizing(command)) |wanted| {
        if (!isResizable(window)) return true;
        winmenu.CloseWindowMenu(screen);
        maximize.handleMaximize(window, wanted.directions | directions.keyboard);
        if (wanted.moves_pointer) focus.movePointerTo(window);
        return true;
    }
    const core = window.frame.*.core;
    switch (command) {
        c.WKBD_WINDOWMENU => winmenu.OpenWindowMenu(window, window.frame_x, window.frame_y + window.frame.*.top_width, c.True),
        c.WKBD_MINIATURIZE => if (!hasAttribute(window, "no_miniaturizable")) {
            winmenu.CloseWindowMenu(screen);
            if (window.protocols.MINIATURIZE_WINDOW) {
                x11_client.wClientSendProtocol(window, global.atom.gnustep.wm_miniaturize_window, event.time);
            } else miniaturize.wIconifyWindow(window);
        },
        c.WKBD_HIDE => {
            const application: ?*c.WApplication = objects.wApplicationOf(window.main_window);
            winmenu.CloseWindowMenu(screen);
            if (application) |known| if (!hasAttribute(known.main_window_desc, "no_appicon")) hide.wHideApplication(known);
        },
        c.WKBD_HIDE_OTHERS => {
            winmenu.CloseWindowMenu(screen);
            hide.wHideOtherApplications(window);
        },
        c.WKBD_KEEP_ON_TOP => toggleLevel(screen, core, c.WMFloatingLevel),
        c.WKBD_KEEP_AT_BOTTOM => toggleLevel(screen, core, c.WMSunkenLevel),
        c.WKBD_OMNIPRESENT => {
            winmenu.CloseWindowMenu(screen);
            window_zig.wWindowSetOmnipresent(window, @intFromBool(!window.flags.omnipresent));
        },
        c.WKBD_RAISE => {
            winmenu.CloseWindowMenu(screen);
            stacking.wRaiseFrame(core);
        },
        c.WKBD_LOWER => {
            winmenu.CloseWindowMenu(screen);
            stacking.wLowerFrame(core);
        },
        c.WKBD_SHADE => if (!hasAttribute(window, "no_shadeable")) {
            if (window.flags.shaded) shade.wUnshadeWindow(window) else shade.wShadeWindow(window);
        },
        c.WKBD_MOVERESIZE => if (isResizable(window) or isMovable(window)) {
            winmenu.CloseWindowMenu(screen);
            keyboardmove.run(window);
        },
        c.WKBD_CLOSE => if (!hasAttribute(window, "no_closable")) {
            winmenu.CloseWindowMenu(screen);
            if (window.protocols.DELETE_WINDOW) x11_client.wClientSendProtocol(window, global.atom.wm.delete_window, event.time);
        },
        c.WKBD_SELECT => toggleSelected(window),
        c.WKBD_RELAUNCH => _ = main.RelaunchWindow(window),
        c.WKBD_MARK_SET => marks.wait(screen, c.MARK_CAPTURE_SET),
        c.WKBD_MARK_UNSET => if (window.mark_key_label != null) window_zig.wWindowUnsetMark(window),
        c.WKBD_MARK_SWAP => marks.wait(screen, c.MARK_CAPTURE_SWAP),
        else => return false,
    }
    return true;
}

const Maximizing = struct { directions: c_int, moves_pointer: bool = true };

fn maximizing(command: c_int) ?Maximizing {
    return switch (command) {
        c.WKBD_MAXIMIZE => .{ .directions = directions.vertical | directions.horizontal, .moves_pointer = false },
        c.WKBD_VMAXIMIZE => .{ .directions = directions.vertical, .moves_pointer = false },
        c.WKBD_HMAXIMIZE => .{ .directions = directions.horizontal },
        c.WKBD_CENTRAL => .{ .directions = directions.central },
        c.WKBD_LHMAXIMIZE => .{ .directions = directions.vertical | directions.left },
        c.WKBD_RHMAXIMIZE => .{ .directions = directions.vertical | directions.right },
        c.WKBD_THMAXIMIZE => .{ .directions = directions.horizontal | directions.top },
        c.WKBD_BHMAXIMIZE => .{ .directions = directions.horizontal | directions.bottom },
        c.WKBD_LTCMAXIMIZE => .{ .directions = directions.left | directions.top },
        c.WKBD_RTCMAXIMIZE => .{ .directions = directions.right | directions.top },
        c.WKBD_LBCMAXIMIZE => .{ .directions = directions.left | directions.bottom },
        c.WKBD_RBCMAXIMIZE => .{ .directions = directions.right | directions.bottom },
        c.WKBD_MAXIMUS => .{ .directions = directions.maximus, .moves_pointer = false },
        else => null,
    };
}

fn toggleLevel(screen: *c.WScreen, core: *c.WCoreWindow, level: c_int) void {
    winmenu.CloseWindowMenu(screen);
    stacking.ChangeStackingLevel(core, if (core.stacking.*.window_level != level) level else c.WMNormalLevel);
}

fn toggleSelected(window: *c.WWindow) void {
    focus.wSelectWindow(window, @intFromBool(!window.flags.selected));
}

/// Returns whether it is a command for a window that had the focus, also if it is not
/// visible now.
fn forWindow(command: c_int, screen: *c.WScreen, window: *c.WWindow) bool {
    switch (command) {
        c.WKBD_MOVE_WORKSPACE1...c.WKBD_MOVE_WORKSPACE10 => {
            const number = inThisLayer(screen, command - c.WKBD_MOVE_WORKSPACE1);
            if (!mayGoTo(screen, number)) return true;
            workspaces.wWorkspaceMake(screen, number - screen.workspace_count + 1);
            windowplace.wWindowChangeWorkspace(window, number);
        },
        c.WKBD_MOVE_NEXTWORKSPACE => windowplace.wWindowChangeWorkspaceRelative(window, 1),
        c.WKBD_MOVE_PREVWORKSPACE => windowplace.wWindowChangeWorkspaceRelative(window, -1),
        c.WKBD_MOVE_LASTWORKSPACE => windowplace.wWindowChangeWorkspace(window, screen.last_workspace),
        c.WKBD_MOVE_NEXTWSLAYER => if (hasNextLayer(screen)) windowplace.wWindowChangeWorkspace(window, screen.current_workspace + layer),
        c.WKBD_MOVE_PREVWSLAYER => if (screen.current_workspace >= layer) windowplace.wWindowChangeWorkspace(window, screen.current_workspace - layer),
        c.WKBD_MOVE_12_TO_6_HEAD => maximize.moveToNextMonitor(window, .clockwise),
        c.WKBD_MOVE_6_TO_12_HEAD => maximize.moveToNextMonitor(window, .counterclockwise),
        else => return false,
    }
    return true;
}

// Workspaces are in layers of ten, because there are ten keys for them

const layer = 10;

fn inThisLayer(screen: *const c.WScreen, key: c_int) c_int {
    return @divTrunc(screen.current_workspace, layer) * layer + key;
}

fn hasNextLayer(screen: *const c.WScreen) bool {
    return inThisLayer(screen, layer) < screen.workspace_count;
}

fn mayGoTo(screen: *const c.WScreen, number: c_int) bool {
    return preferences.ws_advance != 0 or number < screen.workspace_count;
}

/// The first time it gives the shortcut to the windows, and after that it brings them back.
fn windowShortcut(screen: *c.WScreen, maybe: ?*c.WWindow, number: usize) void {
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

fn showWindows(screen: *c.WScreen, windows: *windowlist.Handle) void {
    // Windows that go away meanwhile are taken out of the other one, which may be gone too
    const list = gpa.dupe(*c.WWindow, windowlist.windows(windows.*)) catch common.oom();
    defer gpa.free(list);
    const several = list.len > 1;

    selectwindows.unselectAll(screen);
    const workspace = screen.current_workspace;
    var i = list.len;
    while (i > 0) {
        i -= 1;
        const window = list[i];
        if (window_zig.wWindowIsThere(screen, window) == 0) continue;
        if (several) windowplace.wWindowChangeWorkspace(window, workspace);
        if (focus.wMakeWindowVisible(window) != 0 and several) focus.wSelectWindow(window, c.True);
    }

    // The next time another one gets the focus
    windowlist.rotate(windows.*);
}

const Point = struct { x: c_int, y: c_int };

fn middleOf(rect: c.WMRect) Point {
    return .{
        .x = rect.pos.x + @as(c_int, @intCast(rect.size.width / 2)),
        .y = rect.pos.y + @as(c_int, @intCast(rect.size.height / 2)),
    };
}

fn middleOfMonitor(screen: *c.WScreen) Point {
    return middleOf(xinerama.wGetRectForHead(screen, xinerama.wGetHeadForPointerLocation(screen)));
}

/// The monitors of all screens, one after the other.
fn pointToNextMonitor(screen: *c.WScreen) void {
    var total: c_int = 0;
    var current: c_int = 0;
    for (0..@intCast(global.screen_count)) |i| {
        const other: *c.WScreen = startup.wScreenWithNumber(@intCast(i)).?;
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
        const other: *c.WScreen = startup.wScreenWithNumber(@intCast(i)).?;
        const count = xinerama.wXineramaHeads(other);
        if (next < count) {
            const middle = middleOf(xinerama.wGetRectForHead(other, next));
            input.wWarpPointer(other, middle.x, middle.y);
            events.wSendRequests();
            return;
        }
        next -= count;
    }
}

/// Goes back to the language that the window had before.
fn toggleLanguage(screen: *c.WScreen) void {
    if (preferences.modelock == 0) return;
    const window: *c.WWindow = screen.focused_window orelse return;
    const flags = &window.flags;
    const frame = window.frame;
    if (!flags.mapped or flags.miniaturized or flags.hidden or frame.*.workspace != screen.current_workspace) return;
    const language = keyboard.wLanguage();
    frame.*.languagemode = frame.*.last_languagemode;
    frame.*.last_languagemode = language;
    keyboard.wUseLanguage(frame.*.languagemode);
    keyboard.wLanguageLabel(frame.*.languagemode, &frame.*.language_label);
}
