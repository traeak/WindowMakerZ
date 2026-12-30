//! The menu with the commands for a window. It opens from the titlebar, the miniwindow, the
//! list of windows or with a key. There is one for all windows, it is adapted before it opens.

const std = @import("std");
const common = @import("common.zig");
const dialogs = @import("dialogs.zig");
const directions_zig = @import("directions.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const global = @import("global.zig");
const hide = @import("hide.zig");
const icons = @import("icon.zig");
const inspector = @import("inspector.zig");
const keybindings = @import("keybindings.zig");
const windowlist = @import("windowlist.zig");
const keyboardmove = @import("keyboardmove.zig");
const main = @import("main.zig");
const maximize = @import("maximize.zig");
const menupaint = @import("menupaint.zig");
const menus = @import("menu.zig");
const miniaturize = @import("miniaturize.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const shade = @import("shade.zig");
const shortcuts = @import("shortcuts.zig");
const stacking = @import("stacking.zig");
const window_zig = @import("window.zig");
const windowlevels = @import("windowlevels.zig");
const windowplace = @import("windowplace.zig");
const x11_client = @import("x11/client.zig");
const xinerama = @import("xinerama.zig");
const applications = @import("application.zig");
const screens = @import("screen.zig");
const c = common.c;
const cast = common.cast;
const tr = common.tr;
const hasAttribute = common.hasAttribute;
const isResizable = common.isResizable;

/// In the order of the menu.
const Command = enum(c_int) {
    maximize,
    other_maximization,
    miniaturize,
    shade,
    hide,
    move_resize,
    select,
    move_to,
    attributes,
    options,
    launch,
    close,
    kill,

    fn label(command: Command) [*:0]const u8 {
        return switch (command) {
            .maximize => tr("Maximize"),
            .other_maximization => tr("Other maximization"),
            .miniaturize => tr("Miniaturize"),
            .shade => tr("Shade"),
            .hide => tr("Hide"),
            .move_resize => tr("Resize/Move"),
            .select => tr("Select"),
            .move_to => tr("Move To"),
            .attributes => tr("Attributes..."),
            .options => tr("Options"),
            .launch => tr("Launch"),
            .close => tr("Close"),
            .kill => tr("Kill"),
        };
    }

    fn makeSubmenu(command: Command) ?*const fn (screen: *screens.Screen) *menus.Menu {
        return switch (command) {
            .other_maximization => makeMaximizationMenu,
            .move_to => makeWorkspaceMenu,
            .options => makeOptionsMenu,
            else => null,
        };
    }
};

/// The submenu "Options" begins with these, then come the shortcuts for windows.
const Option = enum(c_int) {
    keep_on_top,
    keep_at_bottom,
    omnipresent,

    fn label(option: Option) [*:0]const u8 {
        return switch (option) {
            .keep_on_top => tr("Keep on top"),
            .keep_at_bottom => tr("Keep at bottom"),
            .omnipresent => tr("Omnipresent"),
        };
    }

    fn key(option: Option) c_int {
        return switch (option) {
            .keep_on_top => keybindings.keep_on_top,
            .keep_at_bottom => keybindings.keep_at_bottom,
            .omnipresent => keybindings.omnipresent,
        };
    }
};
const all_options = std.enums.values(Option);

/// The submenu "Other maximization".
const Maximization = enum(c_int) {
    vertical,
    horizontal,
    central,
    left_half,
    right_half,
    top_half,
    bottom_half,
    top_left,
    top_right,
    bottom_left,
    bottom_right,
    tiled,

    fn label(way: Maximization) [*:0]const u8 {
        return switch (way) {
            .vertical => tr("Vertical"),
            .horizontal => tr("Horizontal"),
            .central => tr("Central"),
            .left_half => tr("Left half"),
            .right_half => tr("Right half"),
            .top_half => tr("Top half"),
            .bottom_half => tr("Bottom half"),
            .top_left => tr("Top left"),
            .top_right => tr("Top right"),
            .bottom_left => tr("Bottom left"),
            .bottom_right => tr("Bottom right"),
            .tiled => tr("Tiled"),
        };
    }

    const Properties = struct { indicator: c_int, key: c_int, directions: c_int };

    fn properties(way: Maximization) Properties {
        return switch (way) {
            .vertical => .{ .indicator = menus.signs.snap_vertically, .key = keybindings.maximize_vertically, .directions = directions_zig.vertical },
            .horizontal => .{ .indicator = menus.signs.snap_horizontally, .key = keybindings.maximize_horizontally, .directions = directions_zig.horizontal },
            .central => .{ .indicator = menus.signs.central, .key = keybindings.central, .directions = directions_zig.central },
            .left_half => .{ .indicator = menus.signs.snap_left, .key = keybindings.maximize_left, .directions = directions_zig.vertical | directions_zig.left },
            .right_half => .{ .indicator = menus.signs.snap_right, .key = keybindings.maximize_right, .directions = directions_zig.vertical | directions_zig.right },
            .top_half => .{ .indicator = menus.signs.snap_top, .key = keybindings.maximize_top, .directions = directions_zig.horizontal | directions_zig.top },
            .bottom_half => .{ .indicator = menus.signs.snap_bottom, .key = keybindings.maximize_bottom, .directions = directions_zig.horizontal | directions_zig.bottom },
            .top_left => .{ .indicator = menus.signs.snap_top_left, .key = keybindings.maximize_top_left, .directions = directions_zig.left | directions_zig.top },
            .top_right => .{ .indicator = menus.signs.snap_top_right, .key = keybindings.maximize_top_right, .directions = directions_zig.right | directions_zig.top },
            .bottom_left => .{ .indicator = menus.signs.snap_bottom_left, .key = keybindings.maximize_bottom_left, .directions = directions_zig.left | directions_zig.bottom },
            .bottom_right => .{ .indicator = menus.signs.snap_bottom_right, .key = keybindings.maximize_bottom_right, .directions = directions_zig.right | directions_zig.bottom },
            .tiled => .{ .indicator = menus.signs.tiled, .key = keybindings.maximus, .directions = directions_zig.maximus },
        };
    }

    /// The key that takes back what `maximized` says of a window.
    fn keyFor(maximized: c_int) c_int {
        const directions = maximized & ~@as(c_int, directions_zig.ignore_monitors | directions_zig.keyboard);
        for (std.enums.values(Maximization)) |way| {
            if (way.properties().directions == directions) return way.properties().key;
        }
        return keybindings.maximize;
    }
};

// Entries

fn entryOf(menu: *menus.Menu, command: Command) *menus.Entry {
    return menu.entries[@intCast(@backingInt(command))];
}

fn entriesOf(menu: *menus.Menu) []const [*c]menus.Entry {
    return menu.entries[0..@intCast(menu.entry_no)];
}

fn submenuOf(menu: *menus.Menu, command: Command) *menus.Menu {
    return menu.cascades[@intCast(entryOf(menu, command).cascade)];
}

fn windowOf(entry: [*c]menus.Entry) *window_zig.Window {
    return @ptrCast(@alignCast(entry.*.clientdata));
}

fn enable(menu: *menus.Menu, command: Command, yes: bool) void {
    menus.wMenuSetEnabled(menu, @backingInt(command), @intFromBool(yes));
}

fn setText(entry: *menus.Entry, text: [*:0]const u8) void {
    common.free(entry.text);
    entry.text = common.copyText(text);
}

fn shortcutOf(key: usize) ?[*:0]u8 {
    return shortcuts.showKey(keybindings.bindings[key]);
}

fn showKey(entry: *menus.Entry, key: c_int) void {
    setShortcut(entry, shortcutOf(@intCast(key)));
}

fn setShortcut(entry: *menus.Entry, text: ?[*:0]u8) void {
    if (entry.rtext) |old| common.free(old);
    entry.rtext = text;
}

const Callback = *const fn (menu: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void;

fn append(menu: *menus.Menu, text: [*:0]const u8, callback: ?Callback) *menus.Entry {
    return menus.wMenuInsertCallback(menu, -1, text, callback, null);
}

// What the entries do

fn commandChosen(menu: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    const window = windowOf(entry);
    const screen: *screens.Screen = menu.*.frame.*.screen_ptr;
    CloseWindowMenu(screen);

    switch (@as(Command, @fromBackingInt(entry.*.order))) {
        .maximize => if (window.flags.maximized != 0) {
            maximize.wUnmaximizeWindow(window);
        } else {
            maximize.wMaximizeWindow(window, directions_zig.vertical | directions_zig.horizontal, xinerama.wGetHeadForWindow(window));
        },
        .miniaturize => if (window.flags.miniaturized) {
            miniaturize.wDeiconifyWindow(window);
        } else if (window.protocols.MINIATURIZE_WINDOW) {
            x11_client.wClientSendProtocol(window, global.atom.gnustep.wm_miniaturize_window, global.timestamp.last_event);
        } else {
            miniaturize.wIconifyWindow(window);
        },
        .shade => if (window.flags.shaded) shade.wUnshadeWindow(window) else shade.wShadeWindow(window),
        .hide => hide.wHideApplication(objects.wApplicationOf(window.main_window)),
        .move_resize => keyboardmove.run(window),
        .select => if (window.flags.miniaturized) {
            if (window.icon != null) icons.wIconSelect(window.icon);
        } else {
            focus.wSelectWindow(window, @intFromBool(!window.flags.selected));
        },
        .attributes => inspector.wShowInspectorForWindow(window),
        .launch => _ = main.RelaunchWindow(window),
        .close => x11_client.wClientSendProtocol(window, global.atom.wm.delete_window, global.timestamp.last_event),
        .kill => {
            // It may close while we ask
            common.retain(window);
            defer common.release(window);
            if (mayKill(screen) and !window.flags.destroyed) x11_client.wClientKill(window);
        },
        .other_maximization, .move_to, .options => {},
    }
}

fn mayKill(screen: *screens.Screen) bool {
    if (preferences.dont_confirm_kill != 0) return true;
    const question = tr("This will kill the application.\nAny unsaved changes will be lost.\nPlease confirm.");
    return dialogs.wMessageDialog(screen, tr("Kill Application"), question, tr("Yes"), tr("No"), null) == dialogs.Answer.default;
}

fn optionChosen(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    const window = windowOf(entry);
    switch (@as(Option, @fromBackingInt(entry.*.order))) {
        .keep_on_top => toggleLevel(window, windowlevels.floating),
        .keep_at_bottom => toggleLevel(window, windowlevels.sunken),
        .omnipresent => window_zig.wWindowSetOmnipresent(window, @intFromBool(!window.flags.omnipresent)),
    }
}

fn levelOf(window: *const window_zig.Window) c_int {
    return window.frame.*.core.*.stacking.*.window_level;
}

fn toggleLevel(window: *window_zig.Window, level: c_int) void {
    stacking.ChangeStackingLevel(window.frame.*.core, if (levelOf(window) != level) level else windowlevels.normal);
}

fn maximizationChosen(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    maximize.handleMaximize(windowOf(entry), @as(Maximization, @fromBackingInt(entry.*.order)).properties().directions);
}

fn workspaceChosen(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    const window = windowOf(entry);
    focus.wSelectWindow(window, c.False);
    windowplace.wWindowChangeWorkspace(window, entry.*.order);
}

/// From now on the key brings back this window, or all that are selected.
fn shortcutChosen(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    const window = windowOf(entry);
    const screen: *screens.Screen = window.screen_ptr;
    const windows = &screen.shortcutWindows[@as(usize, @intCast(entry.*.order)) - all_options.len];

    if (window.flags.selected and screen.selected_windows != null) {
        windowlist.set(windows, windowlist.windows(screen.selected_windows));
    } else windowlist.set(windows, &.{window});

    // It flashes
    focus.wSelectWindow(window, @intFromBool(!window.flags.selected));
    events.wSendRequests();
    common.sleep(3000);
    focus.wSelectWindow(window, @intFromBool(!window.flags.selected));
    events.wSendRequests();
}

// Making the menus

fn make(screen: *screens.Screen) *menus.Menu {
    const menu: *menus.Menu = menus.wMenuCreate(screen, null, c.False);
    for (std.enums.values(Command)) |command| {
        const makeSubmenu = command.makeSubmenu();
        const entry = append(menu, command.label(), if (makeSubmenu == null) commandChosen else null);
        if (makeSubmenu) |makeIt| menus.wMenuEntrySetCascade(menu, entry, makeIt(screen));
    }
    return menu;
}

fn makeMaximizationMenu(screen: *screens.Screen) *menus.Menu {
    const menu: *menus.Menu = menus.wMenuCreate(screen, null, c.False);
    for (std.enums.values(Maximization)) |way| {
        const entry = append(menu, way.label(), maximizationChosen);
        entry.flags.indicator = true;
        entry.flags.indicator_on = true;
        entry.flags.indicator_type = @intCast(way.properties().indicator);
    }
    return menu;
}

fn makeOptionsMenu(screen: *screens.Screen) *menus.Menu {
    const menu: *menus.Menu = menus.wMenuCreate(screen, null, c.False);
    for (all_options) |option| {
        const entry = append(menu, option.label(), optionChosen);
        entry.flags.indicator = true;
        entry.flags.indicator_type = menus.signs.check;
    }
    for (0..screen.shortcutWindows.len) |_| append(menu, "", shortcutChosen).flags.indicator = true;
    return menu;
}

/// The screen knows it too, because it has to follow when workspaces go.
fn makeWorkspaceMenu(screen: *screens.Screen) *menus.Menu {
    const menu: *menus.Menu = menus.wMenuCreate(screen, null, c.False);
    updateWorkspaces(menu);
    screen.workspace_submenu = menu;
    return menu;
}

// Adapting them to a window

fn updateWorkspaces(menu: *menus.Menu) void {
    const screen: *screens.Screen = menu.frame.*.screen_ptr;
    for (screen.workspaces[0..@intCast(screen.workspace_count)], 0..) |workspace, i| {
        var buffer: [c.MAX_WORKSPACENAME_WIDTH + 1]u8 = undefined;
        const name = common.cut(&buffer, std.mem.span(workspace.*.name));
        if (i >= menu.entry_no) {
            _ = append(menu, name, workspaceChosen);
            menu.flags.realized = false;
        } else if (std.mem.orderZ(u8, menu.entries[i].*.text, workspace.*.name) != .eq) {
            setText(menu.entries[i], name);
            menu.flags.realized = false;
        }
        // The keys are for the ten workspaces around the current one
        const near = i / 10 == @divTrunc(screen.current_workspace, 10);
        setShortcut(menu.entries[i], if (near) shortcutOf(keybindings.move_workspace1 + i % 10) else null);
    }
    if (!menu.flags.realized) menupaint.wMenuRealize(menu);
}

fn updateOptions(menu: *menus.Menu, window: *window_zig.Window) void {
    for (all_options) |option| {
        const place = @backingInt(option);
        const entry: *menus.Entry = menu.entries[@intCast(place)];
        entry.clientdata = window;
        entry.flags.indicator_on = switch (option) {
            .keep_on_top => levelOf(window) == windowlevels.floating,
            .keep_at_bottom => levelOf(window) == windowlevels.sunken,
            .omnipresent => common.isOmnipresent(window),
        };
        if (option != .omnipresent) menus.wMenuSetEnabled(menu, place, @intFromBool(!window.flags.miniaturized));
        showKey(entry, option.key());
    }
    menu.flags.realized = false;
    menupaint.wMenuRealize(menu);
}

fn updateMaximizations(menu: *menus.Menu, window: *window_zig.Window) void {
    for (std.enums.values(Maximization)) |way| {
        const entry: *menus.Entry = menu.entries[@intCast(@backingInt(way))];
        entry.clientdata = window;
        showKey(entry, way.properties().key);
    }
    menu.flags.realized = false;
    menupaint.wMenuRealize(menu);
}

/// The shortcuts are at the end of the options.
fn updateShortcuts(menu: *menus.Menu, window: *window_zig.Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    for (entriesOf(menu)[all_options.len..], 0..) |entry, i| {
        if (screen.shortcutWindows[i]) |windows| {
            entry.*.flags.indicator_on = true;
            entry.*.flags.indicator_type = if (windowlist.has(windows, window)) menus.signs.diamond else menus.signs.check;
        } else {
            entry.*.flags.indicator_on = false;
        }

        var buffer: [64]u8 = undefined;
        _ = c.snprintf(&buffer, buffer.len, tr("Set Shortcut %i"), cast(c_int, i + 1));
        if (std.mem.orderZ(u8, entry.*.text, @ptrCast(&buffer)) != .eq) {
            setText(entry, @ptrCast(&buffer));
            menu.flags.realized = false;
        }

        const key = keybindings.window1 + i;
        const has_key = keybindings.bindings[key].keycode != 0;
        const shortcut = if (has_key) shortcutOf(key) else null;
        if (sameText(entry.*.rtext, shortcut)) {
            if (shortcut) |text| common.free(text);
        } else {
            setShortcut(entry, shortcut);
            menu.flags.realized = false;
        }
        menus.wMenuSetEnabled(menu, cast(c_int, all_options.len + i), @intFromBool(has_key));
        entry.*.clientdata = window;
    }
    if (!menu.flags.realized) menupaint.wMenuRealize(menu);
}

fn sameText(a: ?[*:0]const u8, b: ?[*:0]const u8) bool {
    return std.mem.orderZ(u8, a orelse return b == null, b orelse return false) == .eq;
}

fn update(menu: *menus.Menu, window: *window_zig.Window) void {
    updateOptions(submenuOf(menu, .options), window);
    updateMaximizations(submenuOf(menu, .other_maximization), window);
    updateShortcuts(submenuOf(menu, .options), window);

    const flags = &window.flags;
    setText(entryOf(menu, .maximize), if (flags.maximized != 0) tr("Unmaximize") else tr("Maximize"));
    setText(entryOf(menu, .miniaturize), if (flags.miniaturized) tr("Deminiaturize") else tr("Miniaturize"));
    setText(entryOf(menu, .shade), if (flags.shaded) tr("Unshade") else tr("Shade"));
    setText(entryOf(menu, .select), if (flags.selected) tr("Deselect") else tr("Select"));

    const application: ?*applications.Application = objects.wApplicationOf(window.main_window);
    enable(menu, .hide, if (application) |it| !hasAttribute(it.main_window_desc, "no_appicon") else false);
    enable(menu, .close, window.protocols.DELETE_WINDOW and !hasAttribute(window, "no_closable"));
    enable(menu, .miniaturize, !hasAttribute(window, "no_miniaturizable"));
    enable(menu, .maximize, isResizable(window));
    enable(menu, .move_resize, isResizable(window) and !flags.miniaturized);
    enable(menu, .shade, !hasAttribute(window, "no_shadeable") and !flags.miniaturized);
    // Its icon is selected then, but there may be none, see DisableMiniwindows
    enable(menu, .select, !flags.miniaturized or window.icon != null);
    enable(menu, .move_to, !common.isOmnipresent(window));
    enable(menu, .attributes, !flags.inspector_open);

    showKey(entryOf(menu, .maximize), Maximization.keyFor(flags.maximized));
    showKey(entryOf(menu, .miniaturize), keybindings.miniaturize);
    showKey(entryOf(menu, .shade), keybindings.shade);
    showKey(entryOf(menu, .hide), keybindings.hide);
    showKey(entryOf(menu, .move_resize), keybindings.move_resize);
    showKey(entryOf(menu, .select), keybindings.select);
    showKey(entryOf(menu, .launch), keybindings.relaunch);
    showKey(entryOf(menu, .close), keybindings.close);

    for (entriesOf(menu)) |entry| entry.*.clientdata = window;
    const screen: *screens.Screen = window.screen_ptr;
    enableWorkspaces(screen.workspace_submenu, window, screen.current_workspace);

    menu.flags.realized = false;
    menupaint.wMenuRealize(menu);
}

/// All but one.
fn enableWorkspaces(menu: *menus.Menu, window: *window_zig.Window, except: ?c_int) void {
    for (entriesOf(menu), 0..) |entry, i| {
        entry.*.clientdata = window;
        menus.wMenuSetEnabled(menu, @intCast(i), @intFromBool(except == null or i != except.?));
    }
}

// Opening and closing

/// NULL if it was open for this window: then it is closed.
fn prepare(window: *window_zig.Window) ?*menus.Menu {
    const screen: *screens.Screen = window.screen_ptr;
    window.flags.menu_open_for_me = true;

    if (screen.window_menu == null) {
        screen.window_menu = make(screen);
    } else {
        updateWorkspaces(screen.workspace_submenu);
    }
    const menu: *menus.Menu = screen.window_menu;
    if (menu.flags.mapped) {
        menus.wMenuUnmap(menu);
        if (menu.entries[0].*.clientdata == @as(?*anyopaque, window)) return null;
    }
    update(menu, window);
    return menu;
}

fn widthOf(menu: *const menus.Menu) c_int {
    return cast(c_int, menu.frame.*.core.*.width);
}

/// At least half of it has to be on the monitor with the pointer.
fn openAt(menu: *menus.Menu, window: *const window_zig.Window, x: c_int, y: c_int, keyboard: c_int) void {
    const screen: *screens.Screen = menu.frame.*.screen_ptr;
    const head = xinerama.wGetRectForHead(screen, xinerama.wGetHeadForPointerLocation(screen));
    const left = @max(x, head.pos.x - @divTrunc(widthOf(menu), 2));
    if (!window.flags.internal_window) menus.wMenuMapAt(menu, left, @max(y, head.pos.y), keyboard);
}

/// Centered at `x`, but within the width of the window.
pub fn OpenWindowMenu(window: *window_zig.Window, x: c_int, y: c_int, keyboard: c_int) void {
    const menu = prepare(window) orelse return;
    const right = window.frame_x + cast(c_int, window.frame.*.core.*.width);
    const left = @min(x - @divTrunc(widthOf(menu), 2), right - widthOf(menu));
    openAt(menu, window, @max(left, window.frame_x), y, keyboard);
}

/// From the list of windows: the window may be on another workspace.
pub fn OpenWindowMenu2(window: *window_zig.Window, x: c_int, y: c_int, keyboard: c_int) void {
    const menu = prepare(window) orelse return;
    const screen: *screens.Screen = window.screen_ptr;
    enableWorkspaces(screen.workspace_submenu, window, null);
    openAt(menu, window, x - @divTrunc(widthOf(menu), 2), y, keyboard);
}

pub fn OpenMiniwindowMenu(window: *window_zig.Window, x: c_int, y: c_int) void {
    const menu = prepare(window) orelse return;
    menus.wMenuMapAt(menu, x - @divTrunc(widthOf(menu), 2), y, c.False);
}

pub fn CloseWindowMenu(screen: *screens.Screen) void {
    const menu: *menus.Menu = screen.window_menu orelse return;
    if (menu.flags.mapped) menus.wMenuUnmap(menu);
    if (menu.entries[0].*.clientdata != null) windowOf(menu.entries[0]).flags.menu_open_for_me = false;
    menu.entries[0].*.clientdata = null;
}

/// It is made again when it is needed.
pub fn DestroyWindowMenu(screen: *screens.Screen) void {
    const menu = screen.window_menu orelse return;
    menus.wMenuDestroy(menu, c.True);
    screen.window_menu = null;
    // It was one of its submenus
    screen.workspace_submenu = null;
}
