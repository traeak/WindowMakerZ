//! The programs that are running are written to WMState when we end, and started again the
//! next time. Each one is a dictionary with its command and the state of its window.

const std = @import("std");
const Arguments = @import("base").words.Arguments;
const common = @import("common.zig");
const docklaunch = @import("docklaunch.zig");
const main = @import("main.zig");
const names = @import("names.zig");
const objects = @import("x11/objects.zig");
const windowlist = @import("windowlist.zig");
const c = common.c;
const gpa = common.gpa;
const plist = @import("plist.zig");
const properties = @import("x11/properties.zig");
const savedstates = @import("savedstates.zig");
const workspace_zig = @import("workspace.zig");
const application_zig = @import("application.zig");
const screens = @import("screen.zig");
const window_zig = @import("window.zig");
const appicons = @import("appicon.zig");
const docks = @import("dock.zig");
const drawers = @import("drawers.zig");
const proplist = @import("base").proplist;
const PropList = proplist.PropList;
const getText = plist.getText;
const putBool = plist.putBool;
const putText = plist.putText;

const applications = "Applications";
const workspace_key = "Workspace";
const monitor_key = "Monitor";

// Property lists

fn getBool(dictionary: *const PropList, name: [:0]const u8) bool {
    return plist.isTrue(dictionary.get(name));
}

/// 0 if it is missing or no number.
fn getNumber(dictionary: *const PropList, name: [:0]const u8, format: [*:0]const u8) c_uint {
    var number: c_uint = undefined;
    const text = getText(dictionary, name) orelse return 0;
    return if (c.sscanf(text.ptr, format, &number) == 1) number else 0;
}

fn print(dictionary: *PropList, name: []const u8, comptime format: []const u8, args: anytype) void {
    const text = std.fmt.allocPrintSentinel(gpa, format, args, 0) catch common.oom();
    defer gpa.free(text);
    putText(dictionary, name, text);
}

// Saving

/// NULL if we do not know how to start the program, or if it has no name.
fn describe(window: *window_zig.Window, application: ?*application_zig.Application) ?*PropList {
    const screen: *screens.Screen = window.screen_ptr;
    const main_window = window.orig_main_window;
    const source = if (main_window != c.None) main_window else window.client_win;
    const icon: ?*appicons.AppIcon = if (application) |known| known.app_icon else null;

    const command: [*:0]u8 = names.GetCommandForWindow(source) orelse command: {
        const its_icon = icon orelse return null;
        break :command common.copyText(its_icon.command orelse return null);
    };
    defer common.free(command);

    const its_name = properties.PropGetWMClass(source);
    defer its_name.free();
    if (!its_name.is_known) return null;
    const class: [*:0]const u8 = if (its_name.class[0] == 0) window.wm_class orelse its_name.class else its_name.class;

    const state = plist.newDictionary();
    const name = names.EscapeWM_CLASS(its_name.instance, if (class[0] != 0) class else null);
    defer common.free(name);
    putText(state, "Name", name);
    putText(state, "Command", command);
    const workspace = workspace_zig.at(screen, window.frame.?.workspace);
    putText(state, workspace_key, workspace.name);
    putMonitor(state, screen, workspace);
    putBool(state, "Shaded", window.flags.shaded);
    putBool(state, "Miniaturized", window.flags.miniaturized);
    print(state, "Maximized", "0x{X:0>4}", .{window.flags.maximized.toNumber()});
    putBool(state, "Hidden", window.flags.hidden);
    print(state, "ShortcutMask", "{d}", .{shortcutsOf(window)});
    const place = originalPlace(window);
    print(state, "Geometry", "{d}x{d}+{d}+{d}", .{ place.width, place.height, place.x, place.y });
    putText(state, "MarkKey", window.mark_key_label);
    if (icon) |its_icon| {
        if (its_icon.dock) |dock| {
            putText(state, "Dock", nameOfDock(screen, dock));
            if (dock.type == .clip and screen.workspace_sets.items.len > 1) {
                putText(state, "DockMonitor", workspace_zig.at(screen, workspace_zig.ofClip(dock)).home.nameText());
            }
        }
    }
    return state;
}

/// The one that it had before it was maximized or fullscreen.
fn originalPlace(window: *const window_zig.Window) window_zig.Window.Place {
    var place: window_zig.Window.Place = .{ .x = window.frame_x, .y = window.frame_y, .width = window.client.width, .height = window.client.height };
    if (window.flags.fullscreen and window.bfs_geometry.width != 0) place = window.bfs_geometry;
    const old = window.old_geometry;
    const maximized = window.flags.maximized;
    if (old.width != 0 and (maximized.horizontal or maximized.maximus)) {
        place.x = old.x;
        place.width = old.width;
    }
    if (old.height != 0 and (maximized.vertical or maximized.maximus)) {
        place.y = old.y;
        place.height = old.height;
    }
    return place;
}

/// The workspaces of several monitors can have the same name.
fn putMonitor(state: *PropList, screen: *const screens.Screen, workspace: *const workspace_zig.Workspace) void {
    if (screen.workspace_sets.items.len > 1) putText(state, monitor_key, workspace.home.nameText());
}

/// One bit for each number that selects the window.
fn shortcutsOf(window: *window_zig.Window) c_uint {
    var mask: c_uint = 0;
    for (window.screen_ptr.shortcutWindows, 0..) |windows, i| {
        if (windowlist.has(windows, window)) mask |= @as(c_uint, 1) << @intCast(i);
    }
    return mask;
}

/// Old versions wrote numbers. A name can also begin with one, or be one. -1 if there is
/// no such workspace.
fn workspaceOf(screen: *screens.Screen, state: *const PropList) c_int {
    const name = getText(state, workspace_key) orelse return -1;
    if (getText(state, monitor_key)) |monitor| {
        for (workspace_zig.all(screen), 0..) |workspace, i| {
            if (same(workspace.name, name) and std.mem.eql(u8, workspace.home.nameText(), monitor)) return @intCast(i);
        }
    }
    for (workspace_zig.all(screen), 0..) |workspace, i| {
        if (same(workspace.name, name)) return @intCast(i);
    }
    return workspace_zig.wGetWorkspaceNumber(screen, name);
}

/// The clip of a workspace has the name of the workspace, a drawer that of its icon.
fn nameOfDock(screen: *screens.Screen, dock: *docks.Dock) ?[*:0]const u8 {
    if (dock == screen.dock) return "Dock";
    for (workspace_zig.all(screen)) |workspace| {
        if (dock == workspace.clip) return workspace.name;
    }
    return docks.mainIcon(dock).wm_instance;
}

pub fn wSessionSaveState(screen: *screens.Screen) void {
    if (screen.session_state == null) screen.session_state = plist.newDictionary();
    const session = plist.sessionOf(screen).?;

    const list = plist.newArray();
    var saved: std.ArrayList(c.Window) = .empty;
    defer saved.deinit(gpa);

    var next: ?*window_zig.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        const id = window.orig_main_window;
        if (window.transient_for != c.None and window.transient_for != screen.root_win) continue;
        // Windows without a main window can belong to different programs
        const can_differ = id == c.None and common.hasAttribute(window, "shared_appicon");
        if (std.mem.findScalar(c.Window, saved.items, id) != null and !can_differ) continue;
        if (common.hasAttribute(window, "dont_save_session")) continue;
        const state = describe(window, objects.wApplicationOf(window.main_window)) orelse continue;
        list.add(state);
        saved.append(gpa, id) catch common.oom();
    }
    session.unset(applications);
    plist.put(session, applications, list);
    putText(session, workspace_key, workspace_zig.currentOf(screen).name);
    session.unset(monitor_key);
    putMonitor(session, screen, workspace_zig.currentOf(screen));
}

pub fn wSessionClearState(screen: *screens.Screen) void {
    const session = plist.sessionOf(screen) orelse return;
    session.unset(applications);
    session.unset(workspace_key);
    session.unset(monitor_key);
}

// Restoring

/// Without a shell. Returns 0 or less if it did not work.
fn start(screen: *screens.Screen, command: [*:0]const u8) c.pid_t {
    const words: Arguments = .of(std.mem.span(command));
    defer words.free();
    const arguments = words.list;
    if (arguments.len == 0) return 0;

    const pid = std.c.fork();
    if (pid == 0) {
        main.SetupEnvironment(screen);
        _ = execvp(arguments[0].?, arguments);
        c.exit(111);
    }
    return pid;
}

extern "c" fn execvp(file: [*:0]const u8, arguments: [*:null]const ?[*:0]const u8) c_int;

fn readState(screen: *screens.Screen, saved: *const PropList) savedstates.State {
    const maximized: c_int = @bitCast(getNumber(saved, "Maximized", "0x%04X"));
    var state: savedstates.State = .{
        .workspace = workspaceOf(screen, saved),
        .shaded = getBool(saved, "Shaded"),
        .miniaturized = getBool(saved, "Miniaturized"),
        .maximized = if (maximized > 0) .fromNumber(maximized) else null,
        .hidden = getBool(saved, "Hidden"),
        .window_shortcuts = getNumber(saved, "ShortcutMask", "%u"),
    };
    if (getText(saved, "MarkKey")) |label| {
        if (label.len > 0) state.mark_key = common.copyText(label);
    }
    if (getText(saved, "Geometry")) |text| {
        var place: window_zig.Window.Place = .{};
        const complete = c.sscanf(text.ptr, "%ix%i+%i+%i", &place.width, &place.height, &place.x, &place.y) == 4;
        if (complete and place.width != 0 and place.height != 0) state.place = place;
    }
    return state;
}

/// See nameOfDock(). Old versions wrote 0 for the dock, and numbers for the clips.
fn dockWithName(screen: *screens.Screen, name: [*:0]const u8, monitor: ?[:0]const u8) ?*docks.Dock {
    if (std.ascii.eqlIgnoreCase(std.mem.span(name), "Dock")) {
        if (screen.dock) |dock| return dock;
    }
    if (monitor) |its| for (workspace_zig.all(screen)) |workspace| {
        if (same(workspace.name, name) and std.mem.eql(u8, workspace.home.nameText(), its)) return workspace.clip;
    };
    for (workspace_zig.all(screen)) |workspace| {
        if (!same(workspace.name, name)) continue;
        if (workspace.clip) |clip| return clip;
        break;
    }
    for (screen.drawers.items) |drawer| {
        if (same(docks.mainIcon(drawer).wm_instance, name)) return drawer;
    }

    var number: c_int = undefined;
    if (c.sscanf(name, "%i", &number) != 1) return null;
    if (number == 0) return screen.dock;
    if (number < 0 or number > screen.workspaceCount()) return null;
    return workspace_zig.at(screen, number - 1).clip;
}

/// Also if both are NULL.
const same = names.WMStrEqual;

pub fn wSessionRestoreState(screen: *screens.Screen) void {
    const session = plist.sessionOf(screen) orelse return;
    proplist.case_sensitive = true;
    defer proplist.case_sensitive = false;
    const list = session.get(applications) orelse return;
    for (list.items() orelse return) |saved| restore(screen, saved);
}

fn restore(screen: *screens.Screen, saved: *const PropList) void {
    const command = getText(saved, "Command") orelse return;
    const name = names.parseWindowName(saved.get("Name") orelse return, "session");
    if (name.isEmpty()) return;
    defer name.free();

    const state = readState(screen, saved);
    if (getText(saved, "Dock")) |dock_name| {
        if (dockWithName(screen, dock_name, getText(saved, "DockMonitor"))) |dock| {
            for (docks.iconsOf(dock)) |maybe| {
                const icon = maybe orelse continue;
                if (!same(name.instance, icon.wm_instance) or !same(name.class, icon.wm_class) or
                    !same(command, icon.command) or icon.launching) continue;
                return docklaunch.wDockLaunchWithState(icon, state);
            }
        }
    }

    const pid = start(screen, command);
    if (pid > 0) {
        savedstates.wWindowAddSavedState(name.instance, name.class, command, pid, state);
    } else {
        state.free();
    }
}

pub fn wSessionRestoreLastWorkspace(screen: *screens.Screen) void {
    const session = plist.sessionOf(screen) orelse return;
    proplist.case_sensitive = true;
    const is_known = getText(session, workspace_key) != null;
    const workspace = workspaceOf(screen, session);
    proplist.case_sensitive = false;
    if (!is_known) return;
    workspace_zig.showLast(screen);
    if (workspace >= 0 and workspace != workspace_zig.active(screen) and workspace < screen.workspaceCount()) workspace_zig.wWorkspaceChange(screen, workspace);
}
