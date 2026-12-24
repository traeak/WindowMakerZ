//! The programs that are running are written to WMState when we end, and started again the
//! next time. Each one is a dictionary with its command and the state of its window.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;

const applications = "Applications";
const workspace_key = "Workspace";

// Property lists

fn get(dictionary: *c.WMPropList, name: [*:0]const u8) ?*c.WMPropList {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    return c.WMGetFromPLDictionary(dictionary, key);
}

fn getText(dictionary: *c.WMPropList, name: [*:0]const u8) ?[*:0]const u8 {
    return textOf(get(dictionary, name));
}

fn textOf(value: ?*c.WMPropList) ?[*:0]const u8 {
    if (c.WMIsPLString(value) == 0) return null;
    return c.WMGetFromPLString(value);
}

fn getBool(dictionary: *c.WMPropList, name: [*:0]const u8) bool {
    return if (get(dictionary, name)) |value| c.WMPLGetBool(value) != 0 else false;
}

/// 0 if it is missing or no number.
fn getNumber(dictionary: *c.WMPropList, name: [*:0]const u8, format: [*:0]const u8) c_uint {
    var number: c_uint = undefined;
    const text = getText(dictionary, name) orelse return 0;
    return if (c.sscanf(text, format, &number) == 1) number else 0;
}

/// The dictionary keeps `value`, the caller has to release it no more.
fn put(dictionary: *c.WMPropList, name: [*:0]const u8, value: ?*c.WMPropList) void {
    const key = c.WMCreatePLString(name);
    c.WMPutInPLDictionary(dictionary, key, value);
    c.WMReleasePropList(key);
    c.WMReleasePropList(value);
}

fn putText(dictionary: *c.WMPropList, name: [*:0]const u8, text: [*c]const u8) void {
    put(dictionary, name, c.WMCreatePLString(text));
}

fn putBool(dictionary: *c.WMPropList, name: [*:0]const u8, yes: bool) void {
    putText(dictionary, name, if (yes) "Yes" else "No");
}

fn print(dictionary: *c.WMPropList, name: [*:0]const u8, comptime format: []const u8, args: anytype) void {
    const text = std.fmt.allocPrintSentinel(gpa, format, args, 0) catch common.oom();
    defer gpa.free(text);
    putText(dictionary, name, text);
}

fn remove(dictionary: *c.WMPropList, name: [*:0]const u8) void {
    const key = c.WMCreatePLString(name);
    c.WMRemoveFromPLDictionary(dictionary, key);
    c.WMReleasePropList(key);
}

// Saving

/// NULL if we do not know how to start the program, or if it has no name.
fn describe(window: *c.WWindow, application: ?*c.WApplication) ?*c.WMPropList {
    const screen: *c.WScreen = window.screen_ptr;
    const main_window = window.orig_main_window;
    const source = if (main_window != c.None) main_window else window.client_win;
    const icon: ?*c.WAppIcon = if (application) |known| known.app_icon else null;

    const command: [*c]u8 = c.GetCommandForWindow(source) orelse command: {
        const its_icon = icon orelse return null;
        break :command c.wstrdup(its_icon.command orelse return null);
    };
    defer c.wfree(command);

    var class: [*c]u8 = null;
    var instance: [*c]u8 = null;
    const has_name = c.PropGetWMClass(source, &class, &instance) != 0;
    defer c.wfree(class);
    defer c.wfree(instance);
    if (!has_name) return null;
    if (class[0] == 0 and window.wm_class != null) {
        c.wfree(class);
        class = c.wstrdup(window.wm_class);
    }

    const state: *c.WMPropList = c.WMCreatePLDictionary(null, null).?;
    const name = c.EscapeWM_CLASS(instance, if (class[0] != 0) class else null);
    defer c.wfree(name);
    putText(state, "Name", name);
    putText(state, "Command", command);
    putText(state, workspace_key, workspaces(screen)[@intCast(window.frame.*.workspace)].*.name);
    putBool(state, "Shaded", window.flags.shaded);
    putBool(state, "Miniaturized", window.flags.miniaturized);
    print(state, "Maximized", "0x{X:0>4}", .{cast(c_uint, window.flags.maximized)});
    putBool(state, "Hidden", window.flags.hidden);
    print(state, "ShortcutMask", "{d}", .{shortcutsOf(window)});
    print(state, "Geometry", "{d}x{d}+{d}+{d}", .{ window.client.width, window.client.height, window.frame_x, window.frame_y });
    if (window.mark_key_label != null) putText(state, "MarkKey", window.mark_key_label);
    if (icon) |its_icon| {
        if (@as(?*c.WDock, its_icon.dock)) |dock| putText(state, "Dock", nameOfDock(screen, dock));
    }
    return state;
}

/// One bit for each number that selects the window.
fn shortcutsOf(window: *c.WWindow) c_uint {
    var mask: c_uint = 0;
    for (window.screen_ptr.*.shortcutWindows, 0..) |windows, i| {
        if (windows != null and c.WMFindInArray(windows, null, window) != c.WANotFound) mask |= @as(c_uint, 1) << @intCast(i);
    }
    return mask;
}

fn workspaces(screen: *c.WScreen) []const [*c]c.WWorkspace {
    return screen.workspaces[0..@intCast(screen.workspace_count)];
}

/// Old versions wrote numbers. A name can also begin with one, or be one. -1 if there is
/// no such workspace.
fn workspaceWithName(screen: *c.WScreen, name: [*:0]const u8) c_int {
    for (workspaces(screen), 0..) |workspace, i| {
        if (same(workspace.*.name, name)) return @intCast(i);
    }
    return c.wGetWorkspaceNumber(screen, name);
}

/// The clip of a workspace has the name of the workspace, a drawer that of its icon.
fn nameOfDock(screen: *c.WScreen, dock: *c.WDock) [*c]const u8 {
    if (dock == @as(?*c.WDock, screen.dock)) return "Dock";
    for (workspaces(screen)) |workspace| {
        if (dock == @as(?*c.WDock, workspace.*.clip)) return workspace.*.name;
    }
    var next: ?*c.WDrawerChain = screen.drawers;
    while (next) |drawer| : (next = drawer.next) {
        if (dock == @as(?*c.WDock, drawer.adrawer)) break;
    }
    return dock.icon_array[0].*.wm_instance;
}

export fn wSessionSaveState(screen: *c.WScreen) void {
    if (screen.session_state == null) screen.session_state = c.WMCreatePLDictionary(null, null);
    const session = screen.session_state.?;

    const list = c.WMCreatePLArray(null);
    var saved: std.ArrayList(c.Window) = .empty;
    defer saved.deinit(gpa);

    var next: ?*c.WWindow = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        const id = window.orig_main_window;
        if (window.transient_for != c.None and window.transient_for != screen.root_win) continue;
        // Windows without a main window can belong to different programs
        const can_differ = id == c.None and common.hasAttribute(window, "shared_appicon");
        if (std.mem.findScalar(c.Window, saved.items, id) != null and !can_differ) continue;
        if (common.hasAttribute(window, "dont_save_session")) continue;
        const state = describe(window, c.wApplicationOf(window.main_window)) orelse continue;
        c.WMAddToPLArray(list, state);
        c.WMReleasePropList(state);
        saved.append(gpa, id) catch common.oom();
    }
    remove(session, applications);
    put(session, applications, list);
    putText(session, workspace_key, workspaces(screen)[@intCast(screen.current_workspace)].*.name);
}

export fn wSessionClearState(screen: *c.WScreen) void {
    const session = screen.session_state orelse return;
    remove(session, applications);
    remove(session, workspace_key);
}

// Restoring

/// Without a shell. Returns 0 or less if it did not work.
fn start(screen: *c.WScreen, command: [*:0]const u8) c.pid_t {
    var words: [*c][*c]u8 = undefined;
    var count: c_int = undefined;
    c.wtokensplit(@constCast(command), &words, &count);
    if (count == 0) {
        c.wfree(@ptrCast(words));
        return 0;
    }
    defer c.wtokenfree(words, count);
    const arguments = gpa.allocSentinel(?[*:0]const u8, @intCast(count), null) catch common.oom();
    defer gpa.free(arguments);
    for (arguments, words[0..arguments.len]) |*argument, word| argument.* = word;

    const pid = std.c.fork();
    if (pid == 0) {
        c.SetupEnvironment(screen);
        _ = execvp(arguments[0].?, arguments);
        c.exit(111);
    }
    return pid;
}

extern "c" fn execvp(file: [*:0]const u8, arguments: [*:null]const ?[*:0]const u8) c_int;

fn readState(screen: *c.WScreen, saved: *c.WMPropList) *c.WSavedState {
    const state = gpa.create(c.WSavedState) catch common.oom();
    state.* = std.mem.zeroInit(c.WSavedState, .{
        .workspace = if (getText(saved, workspace_key)) |name| workspaceWithName(screen, name) else -1,
        .shaded = @intFromBool(getBool(saved, "Shaded")),
        .miniaturized = @intFromBool(getBool(saved, "Miniaturized")),
        .maximized = @as(c_int, @bitCast(getNumber(saved, "Maximized", "0x%04X"))),
        .hidden = @intFromBool(getBool(saved, "Hidden")),
        .window_shortcuts = getNumber(saved, "ShortcutMask", "%u"),
    });
    if (getText(saved, "MarkKey")) |label| {
        if (label[0] != 0) state.mark_key = c.wstrdup(label);
    }
    if (getText(saved, "Geometry")) |text| {
        const complete = c.sscanf(text, "%ix%i+%i+%i", &state.w, &state.h, &state.x, &state.y) == 4;
        if (!complete or state.w == 0 or state.h == 0) {
            state.w = 0;
            state.h = 0;
        }
    }
    return state;
}

/// See nameOfDock(). Old versions wrote 0 for the dock, and numbers for the clips.
fn dockWithName(screen: *c.WScreen, name: [*:0]const u8) ?*c.WDock {
    if (std.ascii.eqlIgnoreCase(std.mem.span(name), "Dock")) {
        if (@as(?*c.WDock, screen.dock)) |dock| return dock;
    }
    for (workspaces(screen)) |workspace| {
        if (!same(workspace.*.name, name)) continue;
        if (@as(?*c.WDock, workspace.*.clip)) |clip| return clip;
        break;
    }
    var next: ?*c.WDrawerChain = screen.drawers;
    while (next) |drawer| : (next = drawer.next) {
        if (same(drawer.adrawer.*.icon_array[0].*.wm_instance, name)) return drawer.adrawer;
    }

    var number: c_int = undefined;
    if (c.sscanf(name, "%i", &number) != 1) return null;
    if (number == 0) return screen.dock;
    if (number < 0 or number > screen.workspace_count) return null;
    return workspaces(screen)[@intCast(number - 1)].*.clip;
}

/// Also if both are NULL.
fn same(a: [*c]const u8, b: [*c]const u8) bool {
    return c.WMStrEqual(a, b) != 0;
}

export fn wSessionRestoreState(screen: *c.WScreen) void {
    const session = screen.session_state orelse return;
    c.WMPLSetCaseSensitive(c.True);
    defer c.WMPLSetCaseSensitive(c.False);
    const list = get(session, applications) orelse return;
    const count = c.WMGetPropListItemCount(list);
    if (count == 0) return;
    var i: c_int = 0;
    while (i < count) : (i += 1) restore(screen, c.WMGetFromPLArray(list, i).?);
}

fn restore(screen: *c.WScreen, saved: *c.WMPropList) void {
    const command = getText(saved, "Command") orelse return;
    const name = get(saved, "Name") orelse return;
    var instance: [*c]u8 = null;
    var class: [*c]u8 = null;
    c.ParseWindowName(name, &instance, &class, "session");
    if (instance == null and class == null) return;
    defer c.wfree(instance);
    defer c.wfree(class);

    const state = readState(screen, saved);
    if (getText(saved, "Dock")) |dock_name| {
        if (dockWithName(screen, dock_name)) |dock| {
            for (dock.icon_array[0..@intCast(dock.max_icons)]) |maybe| {
                const icon: *c.WAppIcon = maybe orelse continue;
                if (!same(instance, icon.wm_instance) or !same(class, icon.wm_class) or
                    !same(command, icon.command) or icon.launching) continue;
                return c.wDockLaunchWithState(icon, state);
            }
        }
    }

    const pid = start(screen, command);
    if (pid > 0) {
        _ = c.wWindowAddSavedState(instance, class, command, pid, state);
    } else {
        c.wfree(state.mark_key);
        gpa.destroy(state);
    }
}

export fn wSessionRestoreLastWorkspace(screen: *c.WScreen) void {
    const session = screen.session_state orelse return;
    c.WMPLSetCaseSensitive(c.True);
    const name = getText(session, workspace_key);
    c.WMPLSetCaseSensitive(c.False);
    const workspace = workspaceWithName(screen, name orelse return);
    if (workspace >= 0 and workspace != screen.current_workspace and workspace < screen.workspace_count) c.wWorkspaceChange(screen, workspace);
}
