//! Icons of the dock start programs. We notice if one ends before it shows a window, or find
//! the icon when it does.

const std = @import("std");
const Arguments = @import("base").words.Arguments;
const common = @import("common.zig");
const dialogs = @import("dialogs.zig");
const timers = @import("timers.zig");
const dock_file = @import("dock.zig");
const drawers = @import("drawers.zig");
const loop = @import("loop.zig");
const main = @import("main.zig");
const dockmenu = @import("dockmenu.zig");
const mouse = @import("dockmouse.zig");
const placement = @import("placement.zig");
const properties = @import("x11/properties.zig");
const slide = @import("slide.zig");
const stacking = @import("stacking.zig");
const commands = @import("commands.zig");
const cores = @import("x11/window.zig");
const iconpaint = @import("iconpaint.zig");
const names = @import("names.zig");
const xinerama = @import("xinerama.zig");
const appicons = @import("appicon.zig");
const attributes_zig = @import("attributes.zig");
const icons = @import("icon.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const savedstates = @import("savedstates.zig");
const wdefaults = @import("wdefaults.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;

const AppIcon = dock_file.AppIcon;
const Dock = dock_file.Dock;
const Screen = dock_file.Screen;
const coreOf = dock_file.coreOf;
const has_drops = dock_file.has_drops;
const iconsOf = dock_file.iconsOf;
const screenOf = dock_file.screenOf;

/// Also saves the image, for the time when the program does not run.
pub fn paint(icon: *AppIcon) void {
    iconpaint.wIconPaint(icon.icon);
    if (!dock_file.isMainClipIcon(icon) and !drawers.isMainIcon(icon)) appicons.save_appicon(icon);
}

fn paintLater(icon: *AppIcon) void {
    icon.launch_timer = 0;
    paint(icon);
}

const Kind = enum { click, paste, drop };

pub fn launch(icon: *AppIcon, kind: Kind) void {
    if (kind != .drop and icon.launching) return;
    const command: [*:0]const u8 = switch (kind) {
        .click => icon.command,
        .paste => icon.paste_command,
        .drop => if (has_drops) icon.dnd_command else unreachable,
    } orelse return;

    if (!icon.forced_dock) {
        icon.relaunching = icon.running;
        icon.running = true;
    }
    if (icon.wm_instance != null or icon.wm_class != null) {
        var attributes = std.mem.zeroes(attributes_zig.Attributes);
        wdefaults.wDefaultFillAttributes(icon.wm_instance, icon.wm_class, &attributes, null, c.True);
        // Then it will show an icon that we recognize
        if (!attributes.no_appicon and (kind == .drop or !icon.buggy_app)) icon.launching = true else icon.running = false;
    }
    icon.drop_launch = kind == .drop;
    icon.paste_launch = kind == .paste;
    screenOf(icon).last_dock = icon.dock;

    common.retain(icon);
    defer common.release(icon);
    icon.pid = execute(icon, command, null);
    if (icon.destroyed) return;
    if (icon.pid > 0) {
        if (kind == .drop or !icon.buggy_app) return paint(icon);
        // We will not notice when it is there, so it only looks so for a moment
        icon.launching = true;
        paint(icon);
        icon.launching = false;
        timers.stop(&icon.launch_timer);
        icon.launch_timer = timers.start(200, icon, paintLater);
    } else {
        if (kind != .drop) common.warning(@src(), tr("could not launch application %s"), .{icon.command});
        icon.launching = false;
        if (!icon.relaunching) icon.running = false;
    }
}

/// Starts the command. Returns its process, or nothing above 0. The icon may be destroyed after
/// this: use common.retain().
fn execute(icon: *AppIcon, command: [*:0]const u8, saved: ?*savedstates.State) c.pid_t {
    const screen = screenOf(icon);
    // It may ask the user, and the icon may get another command in the settings meanwhile
    const line: [*c]u8 = line: {
        const copy = common.copyText(command);
        defer common.free(copy);
        const question: dockmenu.Question = .begin();
        defer question.end();
        break :line commands.ExpandOptions(screen, copy);
    };
    defer common.free(line);

    const pid = if (line != null and !icon.destroyed) start(screen, line) else 0;
    if (pid <= 0) {
        common.free(saved);
        return pid;
    }
    const state = saved orelse new: {
        const state = gpa.create(savedstates.State) catch common.oom();
        const is_everywhere = icon.dock == screen.dock or icon.dock.*.type == dock_file.kinds.drawer or icon.omnipresent;
        state.* = std.mem.zeroInit(savedstates.State, .{
            .workspace = if (is_everywhere) -1 else screen.current_workspace,
            .hidden = -1,
            .miniaturized = -1,
            .shaded = -1,
        });
        break :new state;
    };
    savedstates.wWindowAddSavedState(icon.wm_instance, icon.wm_class, line, pid, state);
    loop.wAddDeathHandler(pid, ended, screen);
    return pid;
}

/// How we know that the program could not be started.
const failure = 111;

extern "c" fn execvp(file: [*:0]const u8, arguments: [*:null]const ?[*:0]const u8) c_int;

fn start(screen: *Screen, line: [*:0]const u8) c.pid_t {
    const words: Arguments = .of(std.mem.span(line));
    defer words.free();
    const arguments = words.list;
    if (arguments.len == 0) return 0;

    const pid = std.c.fork();
    if (pid != 0) return pid;
    main.SetupEnvironment(screen);
    if (@hasDecl(c, "HAVE_SETSID")) _ = std.c.setsid();
    _ = execvp(arguments[0].?, arguments);
    std.c.exit(failure);
}

fn ended(pid: c.pid_t, status: c_uint, data: ?*anyopaque) callconv(.c) void {
    const screen: *Screen = @ptrCast(@alignCast(data));
    const icon = launchedAs(screen, pid) orelse return;
    if (!icon.relaunching) {
        icon.running = false;
        icon.main_window = c.None;
    }
    wDockFinishLaunch(icon);
    icon.pid = 0;
    if (status != failure) return;

    const command = if (has_drops and icon.drop_launch) icon.dnd_command else if (icon.paste_launch) icon.paste_command else icon.command;
    var text: [c.PATH_MAX]u8 = undefined;
    _ = c.snprintf(&text, text.len, tr("Could not execute command \"%s\""), command);
    _ = dialogs.wMessageDialog(screen, tr("Error"), &text, tr("OK"), null, null);
}

/// The icon may be in another dock now, and the one where it was may be gone.
fn launchedAs(screen: *Screen, pid: c.pid_t) ?*AppIcon {
    if (launchedIn(screen.dock, pid)) |icon| return icon;
    for (screen.workspaces[0..@intCast(screen.workspace_count)]) |workspace| {
        if (launchedIn(workspace.*.clip, pid)) |icon| return icon;
    }
    var others: drawers.Iterator = .all(screen);
    while (others.next()) |drawer| if (launchedIn(drawer, pid)) |icon| return icon;
    return null;
}

fn launchedIn(maybe_dock: ?*Dock, pid: c.pid_t) ?*AppIcon {
    for (iconsOf(maybe_dock orelse return null)) |maybe| if (maybe) |icon| if (icon.launching and icon.pid == pid) return icon;
    return null;
}

/// The program is there, or it has ended.
pub fn wDockFinishLaunch(icon: *AppIcon) void {
    icon.launching = false;
    icon.relaunching = false;
    paint(icon);
}

/// With what we know about its windows. It belongs to the function then.
pub fn wDockLaunchWithState(maybe: ?*AppIcon, state: *savedstates.State) void {
    const icon = maybe orelse return common.free(state);
    if (icon.command == null or icon.running or icon.launching) return common.free(state);
    icon.drop_launch = false;
    icon.paste_launch = false;
    common.retain(icon);
    defer common.release(icon);
    icon.pid = execute(icon, icon.command, state);
    if (icon.destroyed or icon.pid <= 0 or icon.forced_dock or icon.buggy_app) return;
    icon.launching = true;
    paint(icon);
}

pub fn wDockDoAutoLaunch(dock: *Dock, workspace: c_int) void {
    for (iconsOf(dock)) |maybe| if (maybe) |icon| if (icon.auto_launch) {
        const state = gpa.create(savedstates.State) catch common.oom();
        state.* = std.mem.zeroInit(savedstates.State, .{ .workspace = workspace });
        wDockLaunchWithState(icon, state);
    };
}

// Files that are dropped on icons

/// In the dock, in the clip of this workspace or in a drawer.
pub fn iconWith(screen: *Screen, window: c.Window) ?*AppIcon {
    if (withWindow(screen.dock, window)) |icon| return icon;
    if (withWindow(dock_file.currentClip(screen), window)) |icon| return icon;
    var others: drawers.Iterator = .all(screen);
    while (others.next()) |drawer| if (withWindow(drawer, window)) |icon| return icon;
    return null;
}

fn withWindow(dock: ?*Dock, window: c.Window) ?*AppIcon {
    for (iconsOf(dock orelse return null)) |maybe| if (maybe) |icon| if (coreOf(icon).window == window) return icon;
    return null;
}

pub fn receiveDrop(screen: *Screen, window: c.Window) void {
    const icon = iconWith(screen, window) orelse return;
    // Else the program in the icon should get it
    if (icon.icon.*.icon_win == c.None) launch(icon, .drop);
}

// Windows of programs that may have an icon

pub fn wDockFindIconForWindow(dock: *Dock, window: c.Window) ?*AppIcon {
    for (iconsOf(dock)) |maybe| if (maybe) |icon| if (icon.main_window == window) return icon;
    return null;
}

const Program = struct {
    instance: [*c]u8 = null,
    class: [*c]u8 = null,
    command: [*c]u8 = null,

    fn belongsTo(program: Program, icon: *const AppIcon, any_command: bool) bool {
        if (icon.wm_instance == null and icon.wm_class == null) return false;
        if (!icon.launching and icon.running) return false;
        if (differ(icon.wm_instance, program.instance) or differ(icon.wm_class, program.class)) return false;
        if (any_command or program.command == null) return true;
        return icon.command != null and !differ(icon.command, program.command);
    }

    /// Not if one is unknown.
    fn differ(one: ?[*:0]const u8, other: ?[*:0]const u8) bool {
        return std.mem.orderZ(u8, one orelse return false, other orelse return false) != .eq;
    }
};

/// Looks for an icon with the same command first, then for any with the name.
pub fn wDockTrackWindowLaunch(dock: *Dock, window: c.Window) void {
    var program: Program = .{};
    defer for ([_][*c]u8{ program.instance, program.class, program.command }) |text| common.free(text);
    if (properties.PropGetWMClass(window, &program.class, &program.instance) == 0) return;
    program.command = names.GetCommandForWindow(window);

    for ([_]bool{ false, true }) |any_command| for (iconsOf(dock), 0..) |maybe, i| {
        const icon = maybe orelse continue;
        if (icon.main_window == window) return;
        // The main icon is no program
        if (i == 0 and icon.command == null) continue;
        if (program.belongsTo(icon, any_command)) return arrived(dock, icon, window, program);
    };
}

fn arrived(dock: *Dock, icon: *AppIcon, window: c.Window, program: Program) void {
    if (!icon.relaunching) {
        // It has no icon of its own, so we would not know when it ends
        if (objects.wApplicationOf(window) == null) {
            icon.forced_dock = true;
            icon.running = false;
        }
        if (!icon.forced_dock) icon.main_window = window;
    }
    const screen: *Screen = dock.screen_ptr;
    if (preferences.no_animations == 0 and !icon.launching and !screen.flags.startup and !dock.collapsed) {
        icon.launching = true;
        paint(icon);
        slideIn(dock, icon, program);
    }
    wDockFinishLaunch(icon);
}

/// From where the icon would be if it was not docked.
fn slideIn(dock: *const Dock, icon: *const AppIcon, program: Program) void {
    const screen: *Screen = dock.screen_ptr;
    const copy: *AppIcon = appicons.wAppIconCreateForDock(screen, null, program.instance, program.class, icons.tiles.normal);
    defer appicons.wAppIconDestroy(copy);
    var x: c_int = 0;
    var y: c_int = 0;
    placement.PlaceIcon(screen, &x, &y, xinerama.wGetHeadForWindow(copy.icon.*.owner));
    appicons.wAppIconMove(copy, x, y);
    if (dock.lowered) stacking.wLowerFrame(coreOf(copy));
    cores.wCoreMap(coreOf(copy));
    copy.launching = true;
    iconpaint.wIconPaint(copy.icon);
    slide.slide_window(coreOf(copy).window, x, y, icon.x_pos, icon.y_pos);
    cores.wCoreUnmap(coreOf(copy));
}
