//! Starting: the settings, the screens, and the windows that are there already.

const std = @import("std");
const common = @import("common.zig");
const cursors = @import("x11/cursors.zig");
const defaults = @import("defaults.zig");
const display = @import("x11/display.zig");
const dragdrop = @import("x11/dragdrop.zig");
const main = @import("main.zig");
const plist = @import("plist.zig");
const proplist = @import("base").proplist;
const settings = @import("settings.zig");
const shortcuts = @import("settingshortcuts.zig");
const pagerinfo = @import("pagerinfo.zig");
const managed = @import("screen.zig");
const properties = @import("x11/properties.zig");
const session = @import("session.zig");
const switchmenu = @import("switchmenu.zig");
const windowclicks = @import("windowclicks.zig");
const client_zig = @import("client.zig");
const docklaunch = @import("docklaunch.zig");
const docks = @import("dock.zig");
const errors = @import("x11/errors.zig");
const events = @import("x11/events.zig");
const global = @import("global.zig");
const gnustep_zig = @import("gnustep.zig");
const hide = @import("hide.zig");
const input = @import("x11/input.zig");
const keybindings = @import("keybindings.zig");
const loop = @import("loop.zig");
const manage = @import("manage.zig");
const menus = @import("menu.zig");
const miniaturize = @import("miniaturize.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const shade = @import("shade.zig");
const window_zig = @import("window.zig");
const windowplace = @import("windowplace.zig");
const workspaces = @import("workspace.zig");
const x11_client = @import("x11/client.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const tr = common.tr;

/// The ones that we manage, global.screen_count of them.
var screens: []*managed.Screen = &.{};

fn known() []const *managed.Screen {
    return screens[0..cast(usize, global.screen_count)];
}

pub fn wScreenWithNumber(number: c_int) ?*managed.Screen {
    return screens[cast(usize, number)];
}

/// The window may also be another one. Returns null if its screen is not ours.
pub fn wScreenForRootWindow(window: c.Window) ?*managed.Screen {
    if (known().len == 1) return known()[0];
    return withRoot(window) orelse withRoot(x11_client.wRootOf(window));
}

pub fn wScreenForWindow(window: c.Window) ?*managed.Screen {
    if (known().len == 1) return known()[0];
    const root = x11_client.wRootOf(window);
    return if (root != c.None) wScreenForRootWindow(root) else null;
}

fn withRoot(root: c.Window) ?*managed.Screen {
    for (known()) |screen| if (screen.root_win == root) return screen;
    return null;
}

const Atom = struct { [*:0]const u8, *c.Atom };
const wm = &global.atom.wm;
const wmaker = &global.atom.wmaker;
const gnustep = &global.atom.gnustep;

const atoms = [_]Atom{
    .{ "WM_STATE", &wm.state },
    .{ "WM_CHANGE_STATE", &wm.change_state },
    .{ "WM_PROTOCOLS", &wm.protocols },
    .{ "WM_TAKE_FOCUS", &wm.take_focus },
    .{ "WM_DELETE_WINDOW", &wm.delete_window },
    .{ "WM_SAVE_YOURSELF", &wm.save_yourself },
    .{ "WM_CLIENT_LEADER", &wm.client_leader },
    .{ "WM_COLORMAP_WINDOWS", &wm.colormap_windows },
    .{ "WM_COLORMAP_NOTIFY", &wm.colormap_notify },

    .{ "_WINDOWMAKER_MENU", &wmaker.menu },
    .{ "_WINDOWMAKER_STATE", &wmaker.state },
    .{ "_WINDOWMAKER_WM_PROTOCOLS", &wmaker.wm_protocols },
    .{ "_WINDOWMAKER_WM_FUNCTION", &wmaker.wm_function },
    .{ "_WINDOWMAKER_NOTICEBOARD", &wmaker.noticeboard },
    .{ "_WINDOWMAKER_COMMAND", &wmaker.command },
    .{ "_WINDOWMAKER_ICON_SIZE", &wmaker.icon_size },
    .{ "_WINDOWMAKER_ICON_TILE", &wmaker.icon_tile },

    .{ gnustep_zig.atoms.attributes, &gnustep.wm_attr },
    .{ gnustep_zig.atoms.miniaturize, &gnustep.wm_miniaturize_window },
    .{ gnustep_zig.atoms.titlebar_state, &gnustep.titlebar_state },

    .{ "_GTK_APPLICATION_OBJECT_PATH", &global.atom.desktop.gtk_object_path },

    .{ "WM_IGNORE_FOCUS_EVENTS", &wm.ignore_focus_events },

    .{ "_WINDOWMAKER_MARK_KEY", &wmaker.mark_key },
};

fn findAtoms() void {
    var names: [atoms.len][*:0]const u8 = undefined;
    var found: [atoms.len]c.Atom = undefined;
    for (atoms, &names) |atom, *name| name.* = atom[0];
    properties.wAtoms(@ptrCast(&names), names.len, &found);
    for (atoms, found) |atom, value| atom[1].* = value;
}

/// Does not return if there is nothing to manage.
pub fn manageScreens(default_screen_only: bool) void {
    const shortcut = &global.shortcut;
    // CapsLock, NumLock and ScrollLock do not matter for shortcuts
    shortcut.modifiers_mask = 0xff & ~@as(c_uint, c.LockMask) & ~input.wFindLockModifiers();
    shortcut.curpos = null;
    shortcut.chain_timer = 0;
    @memset(std.mem.asBytes(&keybindings.bindings), 0);

    findAtoms();
    if (@hasDecl(c, "USE_DOCK_XDND")) dragdrop.wPrepareDrops();
    cursors.wInitCursors();
    // A crash is not handled here: the monitor process sees it and restarts us
    loop.wLoopHandleSignals();
    errors.wHandleLostServer();

    readSettings();
    errors.wReportErrors();
    findExtensions();

    initScreens(default_screen_only);
    switchmenu.InitializeSwitchMenu();
    for (known()) |screen| restore(screen);
    shortcuts.rebuildTree();

    if (known().len == 0) {
        common.fatal(@src(), tr("could not manage any screen"), .{});
        main.Exit(1);
    }
}

fn readSettings() void {
    const domains = &global.domain;
    domains.wmaker = defaults.open("WindowMaker", true);
    checkDomain(domains.wmaker);
    // What does not change until a restart, and is the same for all screens
    settings.readLasting(plist.of(domains.wmaker.*.dictionary));

    const size = &preferences.icon_size;
    if (size.* < 16) {
        common.warning(@src(), tr("icon size is configured to %i, but it's too small. Using 16 instead"), .{size.*});
        size.* = 16;
    } else if (size.* > 1024) {
        common.warning(@src(), tr("icon size is configured to %i, but it's too large. Using 1024 instead"), .{size.*});
        size.* = 1024;
    }

    domains.root_menu = defaults.open("WMRootMenu", false);
    checkDomain(domains.root_menu);
    defaults.addSharedMenus(domains.root_menu);

    // The names of programs may differ only in case, like xterm and XTerm
    proplist.case_sensitive = true;
    domains.window_attr = defaults.open("WMWindowAttributes", true);
    proplist.case_sensitive = false;
    checkDomain(domains.window_attr);
    // So that something can be added
    if (domains.window_attr.*.dictionary == null) domains.window_attr.*.dictionary = plist.forC(.create(.{ .dictionary = .empty }));
}

fn checkDomain(domain: *const defaults.Domain) void {
    if (domain.dictionary == null) common.warning(@src(), tr("could not read domain \"%s\" from defaults database"), .{domain.domain_name});
}

fn findExtensions() void {
    display.wFindExtensions();
    if (global.xext.xkb.supported != 0) return;
    if (!@hasDecl(c, "KEEP_XKB_LOCK_STATUS")) {
        common.warning(@src(), tr("XKB is not supported."), .{});
    } else if (preferences.modelock != 0) {
        common.warning(@src(), tr("XKB is not supported. KbdModeLock is automatically disabled."), .{});
        preferences.modelock = 0;
    }
}

fn initScreens(default_only: bool) void {
    windowclicks.readWheelButtons();
    const count = if (default_only) 1 else cast(usize, display.wScreenCount());
    screens = gpa.alloc(*managed.Screen, count) catch common.oom();
    global.screen_count = 0;
    for (0..count) |i| {
        const number = if (count == 1) display.wDefaultScreen() else cast(c_int, i);
        const screen: *managed.Screen = managed.init(number) orelse {
            if (count == 1) {
                common.fatal(@src(), tr("it seems that there is already a window manager running"), .{});
                main.Exit(1);
            }
            common.warning(@src(), tr("could not manage screen %i"), .{number});
            continue;
        };
        screens[known().len] = screen;
        global.screen_count += 1;
    }
}

/// Brings back what was there before.
fn restore(screen: *managed.Screen) void {
    const flags = &preferences.flags;
    const last_workspace = pagerinfo.lastWorkspace(screen);
    managed.restoreState(screen);

    if (!flags.nodock and screen.dock != null) screen.last_dock = screen.dock;
    manageAll(screen, flags.restarting == 2);
    menus.wMenuRestoreState(screen);
    if (flags.restarting == 0 and !flags.norestore) session.wSessionRestoreState(screen);
    if (!flags.noautolaunch) launchDocked(screen);

    // Where we were before a restart
    if (last_workspace >= 0) workspaces.wWorkspaceForceChange(screen, last_workspace) else session.wSessionRestoreLastWorkspace(screen);
}

fn launchDocked(screen: *managed.Screen) void {
    const flags = &preferences.flags;
    if (!flags.nodock and screen.dock != null) launch(screen, screen.dock, 0);
    if (!flags.noclip) {
        var i: c_int = 0;
        while (i < screen.workspace_count) : (i += 1) {
            const clip = screen.workspaces[cast(usize, i)].*.clip;
            if (clip != null) launch(screen, clip, i);
        }
    }
    if (!flags.nodrawer) {
        var drawer = screen.drawers;
        while (drawer != null) : (drawer = drawer.*.next) launch(screen, drawer.*.adrawer, 0);
    }
}

fn launch(screen: *managed.Screen, dock: *docks.Dock, workspace: c_int) void {
    screen.last_dock = dock;
    docklaunch.wDockDoAutoLaunch(dock, workspace);
}

/// Manages the windows that are there already. No events can be handled meanwhile.
fn manageAll(screen: *managed.Screen, after_crash: bool) void {
    input.wGrabServer();
    var count: c_uint = 0;
    const children = x11_client.wChildrenOf(screen.root_win, &count);
    defer common.free(children);
    const windows: []c.Window = if (count > 0) children.?[0..count] else &.{};
    screen.flags.startup = true;

    forgetIcons(windows);
    for (windows) |client| {
        if (client == c.None) continue;
        const window: *window_zig.Window = manage.wManageWindow(screen, client) orelse continue;
        applyState(window, windows);
        // It is where it was in the frame, which is gone
        if (after_crash) moveBack(window);
    }
    input.wUngrabServer();
    hideAgain(screen);
    screen.flags.startup = false;

    screen.flags.startup2 = true;
    while (events.wPendingEvents() != 0) {
        var event: events.Event = undefined;
        events.wNextEvent(&event);
        events.wHandleEvent(&event);
    }
    screen.last_workspace = 0;
    workspaces.wWorkspaceForceChange(screen, 0);
    if (!preferences.flags.noclip) docks.wDockShowIcons(screen.workspaces[cast(usize, screen.current_workspace)].*.clip);
    screen.flags.startup2 = false;
}

/// Windows that are the icon of another one are not managed.
fn forgetIcons(windows: []c.Window) void {
    for (windows, 0..) |window, i| {
        if (window == c.None) continue;
        const hints: *c.XWMHints = properties.wGetHints(window) orelse continue;
        defer common.free(hints);
        if (hints.flags & c.IconWindowHint == 0) continue;
        // A window that says that it is its own icon stays
        for (windows, 0..) |*icon, j| if (j != i and icon.* == hints.icon_window) {
            icon.* = c.None;
            break;
        };
    }
}

/// The state comes from what we have saved, or from the hints.
fn applyState(window: *window_zig.Window, windows: []const c.Window) void {
    // Shaded and miniaturized at once is not restored correctly
    if (window.flags.shaded) {
        window.flags.shaded = false;
        shade.wShadeWindow(window);
    }
    const owner = window.transient_for;
    const follows = owner != c.None and std.mem.indexOfScalar(c.Window, windows, owner) != null;
    if (window.flags.miniaturized and !follows) {
        window.flags.skip_next_animation = true;
        window.flags.miniaturized = false;
        miniaturize.wIconifyWindow(window);
    } else {
        client_zig.wClientSetState(window, c.NormalState, c.None);
    }
}

fn moveBack(window: *window_zig.Window) void {
    const border = if (common.hasBorder(window)) window.screen_ptr.*.frame_border_width else 0;
    const titlebar = window.frame.*.titlebar;
    const title: c_int = if (titlebar != null) cast(c_int, titlebar.*.height) else 0;
    windowplace.wWindowMove(window, window.frame_x -% border, window.frame_y -% border -% title);
}

fn hideAgain(screen: *managed.Screen) void {
    var next: ?*window_zig.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        if (!window.flags.hidden) continue;
        const application = objects.wApplicationOf(window.main_window);
        window.flags.hidden = false;
        if (application != null) hide.wHideApplication(application);
    }
}
