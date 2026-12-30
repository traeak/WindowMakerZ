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
const cast = common.cast;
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

    const command: [*c]u8 = names.GetCommandForWindow(source) orelse command: {
        const its_icon = icon orelse return null;
        break :command common.copyText(its_icon.command orelse return null);
    };
    defer common.free(command);

    var class: [*c]u8 = null;
    var instance: [*c]u8 = null;
    const has_name = properties.PropGetWMClass(source, &class, &instance) != 0;
    defer common.free(class);
    defer common.free(instance);
    if (!has_name) return null;
    if (class[0] == 0 and window.wm_class != null) {
        common.free(class);
        class = common.copyText(window.wm_class);
    }

    const state = plist.newDictionary();
    const name = names.EscapeWM_CLASS(instance, if (class[0] != 0) class else null);
    defer common.free(name);
    putText(state, "Name", name);
    putText(state, "Command", command);
    putText(state, workspace_key, workspaces(screen)[@intCast(window.frame.*.workspace)].*.name);
    putBool(state, "Shaded", window.flags.shaded);
    putBool(state, "Miniaturized", window.flags.miniaturized);
    print(state, "Maximized", "0x{X:0>4}", .{cast(c_uint, window.flags.maximized)});
    putBool(state, "Hidden", window.flags.hidden);
    print(state, "ShortcutMask", "{d}", .{shortcutsOf(window)});
    print(state, "Geometry", "{d}x{d}+{d}+{d}", .{ window.client.width, window.client.height, window.frame_x, window.frame_y });
    putText(state, "MarkKey", window.mark_key_label);
    if (icon) |its_icon| {
        if (@as(?*docks.Dock, its_icon.dock)) |dock| putText(state, "Dock", nameOfDock(screen, dock));
    }
    return state;
}

/// One bit for each number that selects the window.
fn shortcutsOf(window: *window_zig.Window) c_uint {
    var mask: c_uint = 0;
    for (window.screen_ptr.*.shortcutWindows, 0..) |windows, i| {
        if (windowlist.has(windows, window)) mask |= @as(c_uint, 1) << @intCast(i);
    }
    return mask;
}

fn workspaces(screen: *screens.Screen) []const [*c]workspace_zig.Workspace {
    return screen.workspaces[0..@intCast(screen.workspace_count)];
}

/// Old versions wrote numbers. A name can also begin with one, or be one. -1 if there is
/// no such workspace.
fn workspaceWithName(screen: *screens.Screen, name: [*:0]const u8) c_int {
    for (workspaces(screen), 0..) |workspace, i| {
        if (same(workspace.*.name, name)) return @intCast(i);
    }
    return workspace_zig.wGetWorkspaceNumber(screen, name);
}

/// The clip of a workspace has the name of the workspace, a drawer that of its icon.
fn nameOfDock(screen: *screens.Screen, dock: *docks.Dock) [*c]const u8 {
    if (dock == @as(?*docks.Dock, screen.dock)) return "Dock";
    for (workspaces(screen)) |workspace| {
        if (dock == @as(?*docks.Dock, workspace.*.clip)) return workspace.*.name;
    }
    var next: ?*drawers.Chain = screen.drawers;
    while (next) |drawer| : (next = drawer.next) {
        if (dock == @as(?*docks.Dock, drawer.adrawer)) break;
    }
    return dock.icon_array[0].*.wm_instance;
}

pub fn wSessionSaveState(screen: *screens.Screen) void {
    if (screen.session_state == null) screen.session_state = plist.forC(plist.newDictionary());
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
    putText(session, workspace_key, workspaces(screen)[@intCast(screen.current_workspace)].*.name);
}

pub fn wSessionClearState(screen: *screens.Screen) void {
    const session = plist.sessionOf(screen) orelse return;
    session.unset(applications);
    session.unset(workspace_key);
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

fn readState(screen: *screens.Screen, saved: *const PropList) *savedstates.State {
    const state = gpa.create(savedstates.State) catch common.oom();
    state.* = std.mem.zeroInit(savedstates.State, .{
        .workspace = if (getText(saved, workspace_key)) |name| workspaceWithName(screen, name) else -1,
        .shaded = @intFromBool(getBool(saved, "Shaded")),
        .miniaturized = @intFromBool(getBool(saved, "Miniaturized")),
        .maximized = @as(c_int, @bitCast(getNumber(saved, "Maximized", "0x%04X"))),
        .hidden = @intFromBool(getBool(saved, "Hidden")),
        .window_shortcuts = getNumber(saved, "ShortcutMask", "%u"),
    });
    if (getText(saved, "MarkKey")) |label| {
        if (label.len > 0) state.mark_key = common.copyText(label);
    }
    if (getText(saved, "Geometry")) |text| {
        const complete = c.sscanf(text.ptr, "%ix%i+%i+%i", &state.w, &state.h, &state.x, &state.y) == 4;
        if (!complete or state.w == 0 or state.h == 0) {
            state.w = 0;
            state.h = 0;
        }
    }
    return state;
}

/// See nameOfDock(). Old versions wrote 0 for the dock, and numbers for the clips.
fn dockWithName(screen: *screens.Screen, name: [*:0]const u8) ?*docks.Dock {
    if (std.ascii.eqlIgnoreCase(std.mem.span(name), "Dock")) {
        if (@as(?*docks.Dock, screen.dock)) |dock| return dock;
    }
    for (workspaces(screen)) |workspace| {
        if (!same(workspace.*.name, name)) continue;
        if (@as(?*docks.Dock, workspace.*.clip)) |clip| return clip;
        break;
    }
    var next: ?*drawers.Chain = screen.drawers;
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
    return names.WMStrEqual(a, b) != 0;
}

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
        if (dockWithName(screen, dock_name)) |dock| {
            for (dock.icon_array[0..@intCast(dock.max_icons)]) |maybe| {
                const icon: *appicons.AppIcon = maybe orelse continue;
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
        common.free(state.mark_key);
        gpa.destroy(state);
    }
}

pub fn wSessionRestoreLastWorkspace(screen: *screens.Screen) void {
    const session = plist.sessionOf(screen) orelse return;
    proplist.case_sensitive = true;
    const name = getText(session, workspace_key);
    proplist.case_sensitive = false;
    const workspace = workspaceWithName(screen, name orelse return);
    if (workspace >= 0 and workspace != screen.current_workspace and workspace < screen.workspace_count) workspace_zig.wWorkspaceChange(screen, workspace);
}
