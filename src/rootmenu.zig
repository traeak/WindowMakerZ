//! The root menu, which starts programs. The user describes it in WMRootMenu.json:
//!
//!     ["Title",
//!       ["Terminal", "SHORTCUT", "Control+t", "EXEC", "xterm -bg black"],
//!       ["Submenu", ["Quit", "EXIT"]]]
//!
//! or gives the name of another file there, which has the same, or a menu as text:
//!
//!     "Title" MENU
//!       "Terminal" SHORTCUT Control+t EXEC xterm -bg black
//!       "Submenu" MENU
//!         "Quit" EXIT
//!       "Submenu" END
//!     "Title" END
//!
//! The commands:
//!
//!     EXEC <program>       runs a program
//!     SHEXEC <command>     runs a command of the shell
//!     OPEN_MENU <file>     a submenu from a file
//!     OPEN_MENU [-noext] <directory> ... [WITH <command>]
//!                          a submenu with the programs in the directories, or with all files
//!                          for the command. -noext hides the extensions of the files.
//!     OPEN_MENU | <command>
//!                          a submenu as the command writes it. With || it runs each time that
//!                          the submenu opens.
//!     OPEN_PLMENU | <command>
//!                          the same for a property list
//!     WORKSPACE_MENU       the submenu of the workspaces
//!     WINDOWS_MENU         the submenu of the windows
//!     ARRANGE_ICONS, HIDE_OTHERS, SHOW_ALL, REFRESH
//!     SAVE_SESSION         keeps the running programs and the state of their windows for the
//!                          next start
//!     CLEAR_SESSION        forgets them. Without effect if SaveSessionOnExit is set.
//!     INFO_PANEL, LEGAL_PANEL
//!     RESTART [<program>]  starts again, or another window manager
//!     EXIT [QUICK]         ends the window manager, QUICK does not ask
//!     SHUTDOWN [QUICK]     ends the X server

const std = @import("std");
const base = @import("base");
const common = @import("common.zig");
const hide = @import("hide.zig");
const labels = @import("shortcuts.zig");
const plist = @import("plist.zig");
const session = @import("session.zig");
const proplist = base.proplist;
const settingshortcuts = @import("settingshortcuts.zig");
const shutdown_zig = @import("shutdown.zig");
const switchmenu = @import("switchmenu.zig");
const colors = @import("x11/colors.zig");
const dialogs = @import("dialogs.zig");
const display = @import("x11/display.zig");
const keyboard_zig = @import("x11/keyboard.zig");
const main = @import("main.zig");
const present = @import("x11/present.zig");
const stacking = @import("stacking.zig");
const aboutpanels = @import("aboutpanels.zig");
const arrange = @import("arrange.zig");
const commands = @import("commands.zig");
const global = @import("global.zig");
const input = @import("x11/input.zig");
const keybindings = @import("keybindings.zig");
const keytree = @import("keytree.zig");
const menus = @import("menu.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const modified = @import("defaults.zig").modified;
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const Line = base.menuparser.Line;
const Parser = base.menuparser.Parser;
const PropList = proplist.PropList;
const eql = std.mem.eql;
const span = std.mem.span;

/// A file may only have the name of another file, which may be the file itself.
const max_files = 16;

/// For the timestamp of a submenu from a command.
const read_again = 0;
const keep = 1;

const Callback = fn ([*c]menus.Menu, [*c]menus.Entry) callconv(.c) void;

// Shortcuts

/// Several keys if they have to be pressed one after the other.
const Shortcut = struct {
    node: std.SinglyLinkedList.Node = .{},
    modifiers: std.ArrayList(c_uint) = .empty,
    codes: std.ArrayList(c.KeyCode) = .empty,
    menu: *menus.Menu,
    entry: *menus.Entry,

    /// Null after a warning if we do not know the keys. There may be no key at all.
    fn create(source: [*:0]const u8, text: [*:0]const u8, menu: *menus.Menu, entry: *menus.Entry) ?*Shortcut {
        const shortcut = gpa.create(Shortcut) catch common.oom();
        shortcut.* = .{ .menu = menu, .entry = entry };
        var buffer: [keybindings.text_size]u8 = undefined;
        var words = std.mem.tokenizeScalar(u8, common.cut(&buffer, span(text)), ' ');
        while (words.next()) |word| {
            if (shortcut.addKey(source, text, word)) continue;
            shortcut.destroy();
            return null;
        }
        return shortcut;
    }

    fn addKey(shortcut: *Shortcut, source: [*:0]const u8, text: [*:0]const u8, word: []const u8) bool {
        var buffer: [keybindings.text_size]u8 = @splat(0);
        @memcpy(buffer[0..word.len], word);
        var name: [*:0]u8 = @ptrCast(&buffer);
        var modifiers: c_uint = 0;
        while (std.mem.findScalar(u8, span(name), '+')) |plus| {
            name[plus] = 0;
            const modifier = keyboard_zig.wModifierNamed(name);
            if (modifier < 0) {
                common.warning(@src(), tr("%s: invalid key modifier \"%s\""), .{ source, name });
                return false;
            }
            modifiers |= @intCast(modifier);
            name += plus + 1;
        }
        const symbol = keyboard_zig.wKeysymNamed(name);
        if (symbol == c.NoSymbol) {
            common.warning(@src(), tr("%s: invalid kbd shortcut specification \"%s\" for entry %s"), .{ source, text, shortcut.entry.text });
            return false;
        }
        const code = keyboard_zig.wKeycodeOf(symbol);
        if (code == 0) {
            common.warning(@src(), tr("%s: invalid key in shortcut \"%s\" for entry %s"), .{ source, text, shortcut.entry.text });
            return false;
        }
        shortcut.modifiers.append(gpa, modifiers) catch common.oom();
        shortcut.codes.append(gpa, code) catch common.oom();
        return true;
    }

    fn destroy(shortcut: *Shortcut) void {
        shortcut.modifiers.deinit(gpa);
        shortcut.codes.deinit(gpa);
        gpa.destroy(shortcut);
    }

    fn from(node: *std.SinglyLinkedList.Node) *Shortcut {
        return @fieldParentPtr("node", node);
    }
};

/// Of all menus that are here, the last one first.
var shortcuts: std.SinglyLinkedList = .{};

pub fn wRootMenuInsertIntoTree() void {
    var next = shortcuts.first;
    while (next) |node| : (next = node.next) {
        const shortcut: *const Shortcut = .from(node);
        const count: c_int = @intCast(shortcut.codes.items.len);
        const leaf = keytree.wKeyTreeInsert(&keytree.tree, shortcut.modifiers.items.ptr, shortcut.codes.items.ptr, count) orelse continue;
        const action: *keytree.Action = keytree.wKeyNodeAddAction(leaf, .menu);
        action.u.menu.menu = shortcut.menu;
        action.u.menu.entry = shortcut.entry;
    }
}

/// So that they work while this window has the focus.
pub fn wRootMenuBindShortcuts(window: c.Window) void {
    var next = shortcuts.first;
    while (next) |node| : (next = node.next) {
        const shortcut: *const Shortcut = .from(node);
        if (shortcut.codes.items.len > 0) input.wGrabKey(window, shortcut.codes.items[0], shortcut.modifiers.items[0]);
    }
}

fn bindAgain(screen: *screens.Screen) void {
    var next: ?*windows.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) {
        input.wUngrabKeys(window.frame.*.core.*.window);
        if (!common.hasAttribute(window, "no_bind_keys")) windows.wWindowSetKeyGrabs(window);
    }
}

/// The menu is about to be destroyed.
fn removeShortcuts(menu: [*c]menus.Menu) callconv(.c) void {
    var old = shortcuts;
    shortcuts = .{};
    while (old.popFirst()) |node| {
        const shortcut: *Shortcut = .from(node);
        if (shortcut.menu == @as(*menus.Menu, menu)) shortcut.destroy() else shortcuts.prepend(node);
    }
    const screen = menu.*.menu.*.screen_ptr;
    screen.*.flags.root_menu_changed_shortcuts = true;
    // It still knows the entries of this menu
    settingshortcuts.rebuildTree();
}

// What the entries do

fn screenOf(menu: *const menus.Menu) *screens.Screen {
    return menu.frame.*.screen_ptr;
}

fn execute(menu: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    commands.ExecuteInputCommand(screenOf(menu), @ptrCast(entry.*.clientdata));
}

/// EXIT and SHUTDOWN have this instead of data.
fn isQuick(entry: *const menus.Entry) bool {
    return @intFromPtr(entry.clientdata) == commands.quick;
}

fn exit(menu: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    commands.ExecuteExitCommand(screenOf(menu), if (isQuick(entry)) commands.quick else 0);
}

fn shutdown(menu: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    // The dialog lets the user open the menu again
    const static = struct {
        var inside = false;
    };
    if (static.inside) return;
    static.inside = true;
    defer static.inside = false;

    if (!isQuick(entry)) {
        const save_session = preferences.save_session_on_exit;
        const answer = dialogs.wExitDialog(
            screenOf(menu),
            tr("Kill X session"),
            tr("Kill Window System session?\n(all applications will be closed)"),
            tr("Kill"),
            tr("Cancel"),
            null,
        );
        // The dialog can change it
        if (answer == dialogs.Answer.alternate) preferences.save_session_on_exit = save_session;
        if (answer != dialogs.Answer.default) return;
    }
    shutdown_zig.Shutdown(.kill);
}

fn restart(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    shutdown_zig.Shutdown(.restart);
    main.Restart(@ptrCast(entry.*.clientdata), c.False);
    main.Restart(null, c.True);
}

fn refresh(menu: [*c]menus.Menu, _: [*c]menus.Entry) callconv(.c) void {
    present.wRepaintScreen(screenOf(menu));
}

fn arrangeIcons(menu: [*c]menus.Menu, _: [*c]menus.Entry) callconv(.c) void {
    arrange.wArrangeIcons(screenOf(menu), c.True);
}

fn showAll(menu: [*c]menus.Menu, _: [*c]menus.Entry) callconv(.c) void {
    hide.showAll(screenOf(menu));
}

fn hideOthers(menu: [*c]menus.Menu, _: [*c]menus.Entry) callconv(.c) void {
    hide.wHideOtherApplications(screenOf(menu).focused_window);
}

fn saveSession(menu: [*c]menus.Menu, _: [*c]menus.Entry) callconv(.c) void {
    const screen = screenOf(menu);
    if (preferences.save_session_on_exit == 0) session.wSessionSaveState(screen);
    screens.wScreenSaveState(screen);
}

fn clearSession(menu: [*c]menus.Menu, _: [*c]menus.Entry) callconv(.c) void {
    session.wSessionClearState(screenOf(menu));
    screens.wScreenSaveState(screenOf(menu));
}

fn showInfoPanel(menu: [*c]menus.Menu, _: [*c]menus.Entry) callconv(.c) void {
    aboutpanels.wShowInfoPanel(screenOf(menu));
}

fn showLegalPanel(menu: [*c]menus.Menu, _: [*c]menus.Entry) callconv(.c) void {
    aboutpanels.wShowLegalPanel(screenOf(menu));
}

/// Those without a parameter.
const simple_commands: std.StaticStringMap(*const Callback) = .initComptime(.{
    .{ "REFRESH", refresh },
    .{ "ARRANGE_ICONS", arrangeIcons },
    .{ "SHOW_ALL", showAll },
    .{ "HIDE_OTHERS", hideOthers },
    .{ "SAVE_SESSION", saveSession },
    .{ "CLEAR_SESSION", clearSession },
    .{ "INFO_PANEL", showInfoPanel },
    .{ "LEGAL_PANEL", showLegalPanel },
});

// Entries

fn createMenu(screen: *screens.Screen, title: ?[*:0]const u8, is_main: bool) *menus.Menu {
    const menu: *menus.Menu = menus.wMenuCreate(screen, title, @intFromBool(is_main));
    menu.on_destroy = removeShortcuts;
    return menu;
}

fn add(menu: *menus.Menu, title: ?[*:0]const u8, callback: ?*const Callback, data: ?*anyopaque) *menus.Entry {
    return menus.wMenuInsertCallback(menu, -1, title, callback, data);
}

/// The entry frees the text.
fn addWithText(menu: *menus.Menu, title: ?[*:0]const u8, callback: *const Callback, text: ?[*:0]u8) *menus.Entry {
    const entry = add(menu, title, callback, text);
    entry.free_cdata = c.free;
    return entry;
}

fn addSubmenu(menu: *menus.Menu, title: ?[*:0]const u8, submenu: *menus.Menu) *menus.Entry {
    const entry = add(menu, title, null, null);
    menus.wMenuEntrySetCascade(menu, entry, submenu);
    return entry;
}

/// The submenu is empty until it opens.
fn addLater(menu: *menus.Menu, title: ?[*:0]const u8, callback: *const Callback, parameter: [*:0]const u8) *menus.Entry {
    const path: [*:0]u8 = if (base.files.find(c.DEF_CONFIG_PATHS, span(parameter))) |found| found.ptr else common.copyText(parameter);
    const submenu = createMenu(screenOf(menu), title, false);
    const entry = addWithText(menu, title, callback, path);
    menus.wMenuEntrySetCascade(menu, entry, submenu);
    return entry;
}

fn addWorkspaces(menu: *menus.Menu, title: ?[*:0]const u8) ?*menus.Entry {
    const screen = screenOf(menu);
    if (screen.flags.added_workspace_menu) {
        common.warning(@src(), tr("There are more than one WORKSPACE_MENU commands in the applications menu. Only one is allowed."), .{});
        return null;
    }
    screen.flags.added_workspace_menu = true;
    const submenu: *menus.Menu = workspaces.wWorkspaceMenuMake(screen, c.True);
    submenu.on_destroy = forgetWorkspaces;
    screen.workspace_menu = submenu;
    const entry = addSubmenu(menu, title, submenu);
    workspaces.wWorkspaceMenuUpdate(screen, submenu);
    return entry;
}

fn forgetWorkspaces(menu: [*c]menus.Menu) callconv(.c) void {
    const screen = screenOf(menu);
    if (screen.workspace_menu == menu) screen.workspace_menu = null;
}

fn addWindows(menu: *menus.Menu, title: ?[*:0]const u8) ?*menus.Entry {
    const screen = screenOf(menu);
    if (screen.flags.added_windows_menu) {
        common.warning(@src(), tr("There are more than one WINDOWS_MENU commands in the applications menu. Only one is allowed."), .{});
        return null;
    }
    screen.flags.added_windows_menu = true;
    const submenu: *menus.Menu = menus.wMenuCreate(screen, tr("Window List"), c.False);
    submenu.on_destroy = forgetWindows;
    screen.switch_menu = submenu;
    var next: ?*windows.Window = screen.focused_window;
    while (next) |window| : (next = window.prev) switchmenu.UpdateSwitchMenu(screen, window, switchmenu.news.added);
    return addSubmenu(menu, title, submenu);
}

fn forgetWindows(menu: [*c]menus.Menu) callconv(.c) void {
    const screen = screenOf(menu);
    if (screen.switch_menu == menu) screen.switch_menu = null;
}

const Item = struct {
    title: ?[*:0]const u8,
    shortcut: ?[*:0]const u8 = null,
    command: [*:0]const u8,
    parameter: ?[*:0]const u8,
};

/// Warnings name the source.
fn addItem(menu: *menus.Menu, item: Item, source: [*:0]const u8) void {
    const command = span(item.command);
    const opens_menu = eql(u8, command, "OPEN_MENU");
    const opens_plist = eql(u8, command, "OPEN_PLMENU");
    const entry = if (opens_menu or opens_plist or eql(u8, command, "EXEC") or eql(u8, command, "SHEXEC")) with_parameter: {
        const parameter = item.parameter orelse {
            common.warning(@src(), tr("%s:missing parameter for menu command \"%s\""), .{ source, item.command });
            return;
        };
        if (opens_menu) break :with_parameter addLater(menu, item.title, openMenu, parameter);
        if (opens_plist) break :with_parameter addLater(menu, item.title, openPlistMenu, parameter);
        const text = if (eql(u8, command, "EXEC"))
            (std.fmt.allocPrintSentinel(common.gpa, "exec {s}", .{parameter}, 0) catch common.oom()).ptr
        else
            common.copyText(parameter);
        break :with_parameter addWithText(menu, item.title, execute, text);
    } else if (simple_commands.get(command)) |callback|
        add(menu, item.title, callback, null)
    else if (eql(u8, command, "EXIT") or eql(u8, command, "SHUTDOWN")) end: {
        const quick = item.parameter != null and eql(u8, span(item.parameter.?), "QUICK");
        const callback = if (eql(u8, command, "EXIT")) &exit else &shutdown;
        break :end add(menu, item.title, callback, if (quick) @ptrFromInt(commands.quick) else null);
    } else if (eql(u8, command, "RESTART"))
        addWithText(menu, item.title, restart, if (item.parameter) |program| common.copyText(program) else null)
    else if (eql(u8, command, "WORKSPACE_MENU"))
        addWorkspaces(menu, item.title) orelse return
    else if (eql(u8, command, "WINDOWS_MENU"))
        addWindows(menu, item.title) orelse return
    else {
        common.warning(@src(), tr("%s:unknown command \"%s\" in menu config."), .{ source, item.command });
        return;
    };

    const text = item.shortcut orelse return;
    if (opens_menu or opens_plist) {
        common.warning(@src(), tr("%s:can't add shortcut for entry \"%s\""), .{ source, item.title });
        return;
    }
    const shortcut = Shortcut.create(source, text, menu, entry) orelse return;
    shortcuts.prepend(&shortcut.node);
    menu.menu.*.screen_ptr.*.flags.root_menu_changed_shortcuts = true;
    entry.rtext = labels.show(text);
}

// Submenus that are read when they open

/// What comes after OPEN_MENU or OPEN_PLMENU.
const Source = struct {
    arena: std.heap.ArenaAllocator,
    /// Files, directories and -noext, or the words of a command that begins with |.
    words: std.ArrayList([:0]const u8) = .empty,
    /// After WITH.
    command: ?[:0]const u8 = null,

    fn parse(text: [*:0]const u8) Source {
        var source: Source = .{ .arena = .init(gpa) };
        const arena = source.arena.allocator();
        var rest: ?[]const u8 = span(text);
        while (rest) |line| {
            const word, rest = split(line) orelse break;
            if (eql(u8, word, "WITH")) {
                if (rest) |command| {
                    source.command = arena.dupeSentinel(u8, command, 0) catch common.oom();
                } else common.warning(@src(), tr("%s: missing command"), .{text});
                break;
            }
            source.words.append(arena, arena.dupeSentinel(u8, word, 0) catch common.oom()) catch common.oom();
        }
        return source;
    }

    /// The first word, and what follows if there is more. Null if a quote is missing.
    fn split(line: []const u8) ?struct { []const u8, ?[]const u8 } {
        const blanks = " \t";
        const start = std.mem.trimStart(u8, line, blanks);
        if (start.len > 0 and start[0] == '"') {
            const end = std.mem.findScalarPos(u8, start, 1, '"') orelse {
                common.warning(@src(), tr("%s: unmatched '\"' in menu file"), .{start.ptr + 1});
                return null;
            };
            return .{ start[1..end], more(start[end + 1 ..]) };
        }
        var end: usize = 0;
        while (end < start.len and std.mem.findScalar(u8, blanks, start[end]) == null) {
            if (start[end] == '\\') end += 1;
            if (end < start.len) end += 1;
        }
        return .{ start[0..end], if (end < start.len) more(start[end + 1 ..]) else null };
    }

    fn more(text: []const u8) ?[]const u8 {
        const rest = std.mem.trimStart(u8, text, " \t");
        return if (rest.len > 0) rest else null;
    }

    fn isValid(source: *const Source) bool {
        return source.words.items.len > 0 and source.words.items[0].len > 0;
    }

    fn isPipe(source: *const Source) bool {
        return source.words.items[0][0] == '|';
    }

    /// The command as it is in the menu, with | or ||. Null if it is too long.
    fn pipe(source: *Source) ?[:0]const u8 {
        const text = std.mem.joinZ(source.arena.allocator(), " ", source.words.items) catch common.oom();
        return if (text.len < c.MAXLINE) text else null;
    }
};

/// Null before the first time.
fn submenuOf(menu: *const menus.Menu, entry: *const menus.Entry) ?*menus.Menu {
    return menu.cascades[@intCast(entry.cascade)];
}

fn replaceSubmenu(menu: *menus.Menu, entry: *menus.Entry, submenu: *menus.Menu) void {
    menus.wMenuEntryRemoveCascade(menu, entry);
    menus.wMenuEntrySetCascade(menu, entry, submenu);
}

/// OPEN_MENU
fn openMenu(menu: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    const text: [*:0]const u8 = @ptrCast(entry.*.clientdata);
    var source: Source = .parse(text);
    defer source.arena.deinit();
    if (!source.isValid()) {
        common.warning(@src(), tr("invalid OPEN_MENU specification: %s"), .{text});
        return;
    }
    const submenu = if (source.isPipe())
        fromPipe(menu, entry, &source, readTextPipe)
    else
        readPlistFile(screenOf(menu), source.words.items[0]) orelse fromFiles(menu, entry, &source);
    if (submenu) |new| replaceSubmenu(menu, entry, new);
}

/// OPEN_PLMENU
fn openPlistMenu(menu: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    const text: [*:0]const u8 = @ptrCast(entry.*.clientdata);
    var source: Source = .parse(text);
    defer source.arena.deinit();
    if (!source.isValid()) {
        common.warning(@src(), tr("invalid OPEN_PLMENU specification: %s"), .{text});
        return;
    }
    if (!source.isPipe()) return;
    if (fromPipe(menu, entry, &source, readPlistPipe)) |new| replaceSubmenu(menu, entry, new);
}

/// Null if there is nothing new.
fn fromPipe(menu: *menus.Menu, entry: *menus.Entry, source: *Source, read: *const fn (*screens.Screen, *Source) ?*menus.Menu) ?*menus.Menu {
    if (submenuOf(menu, entry)) |old| if (old.timestamp != read_again) return null;
    const submenu = read(screenOf(menu), source) orelse return null;
    submenu.timestamp = if (std.mem.startsWith(u8, source.words.items[0], "||")) read_again else keep;
    return submenu;
}

/// Null if there is nothing new.
fn fromFiles(menu: *menus.Menu, entry: *menus.Entry, source: *Source) ?*menus.Menu {
    const text: [*:0]const u8 = @ptrCast(entry.clientdata);
    var newest: c_longlong = 0;
    var first: ?[:0]const u8 = null;
    for (source.words.items) |*word| {
        if (eql(u8, word.*, "-noext")) continue;
        word.* = localized(source.arena.allocator(), word.*);
        if (statOf(word.*)) |stat| {
            newest = @max(newest, modified(stat));
            if (first == null) first = word.*;
        } else common.err(@src(), tr("%s:could not stat menu"), .{word.ptr});
    }
    const path = first orelse {
        common.err(@src(), tr("%s:could not stat menu:%s"), .{ "OPEN_MENU", text });
        return null;
    };
    if (submenuOf(menu, entry)) |old| if (old.timestamp >= newest) return null;

    const stat = statOf(path) orelse return null;
    if (isDirectory(stat)) {
        const submenu = readDirectories(screenOf(menu), entry.text, source) orelse return null;
        submenu.timestamp = newest;
        return submenu;
    }
    if (!isFile(stat)) return null;
    if (source.command != null or source.words.items.len > 1)
        common.warning(@src(), tr("too many parameters in OPEN_MENU: %s"), .{text});
    const submenu = readTextFile(screenOf(menu), path) orelse return null;
    submenu.timestamp = modified(stat);
    return submenu;
}

// Files

fn statOf(path: [*:0]const u8) ?c.struct_stat {
    var stat: c.struct_stat = undefined;
    return if (c.stat(path, &stat) == 0) stat else null;
}

fn isDirectory(stat: c.struct_stat) bool {
    return stat.st_mode & c.S_IFMT == c.S_IFDIR;
}

fn isFile(stat: c.struct_stat) bool {
    return stat.st_mode & c.S_IFMT == c.S_IFREG;
}

/// Without the variables, and in the language of the user if there is such a file.
fn localized(arena: std.mem.Allocator, name: [:0]const u8) [:0]const u8 {
    const path = expanded(arena, name);
    return translated(arena, path) orelse path;
}

fn expanded(arena: std.mem.Allocator, name: [:0]const u8) [:0]const u8 {
    const path = base.files.expand(name) orelse return name;
    defer common.gpa.free(path);
    return arena.dupeSentinel(u8, path, 0) catch common.oom();
}

/// For the locale de_AT.UTF-8 it is menu.de_AT.UTF-8, menu.de_AT or menu.de.
fn translated(arena: std.mem.Allocator, path: []const u8) ?[:0]const u8 {
    var locale: []const u8 = span(@as(?[*:0]const u8, global.locale) orelse return null);
    if (existing(arena, path, locale)) |found| return found;
    for ([_]u8{ '.', '_' }) |separator| {
        locale = locale[0 .. std.mem.findScalar(u8, locale, separator) orelse continue];
        if (existing(arena, path, locale)) |found| return found;
    }
    return null;
}

fn existing(arena: std.mem.Allocator, path: []const u8, locale: []const u8) ?[:0]const u8 {
    const name = std.fmt.allocPrintSentinel(arena, "{s}.{s}", .{ path, locale }, 0) catch common.oom();
    return if (std.c.access(name, std.c.F_OK) == 0) name else null;
}

// Directories

const Found = struct {
    directory: [:0]const u8,
    name: [:0]const u8,

    fn comesBefore(_: void, a: Found, b: Found) bool {
        return std.mem.lessThan(u8, a.name, b.name);
    }

    /// For the parser of OPEN_MENU, or for the shell.
    fn path(found: Found, arena: std.mem.Allocator) []const u8 {
        const has_space = std.mem.findScalar(u8, found.directory, ' ') != null or std.mem.findScalar(u8, found.name, ' ') != null;
        const quote = if (has_space) "\"" else "";
        return std.fmt.allocPrint(arena, "{s}{s}/{s}{s}", .{ quote, found.directory, found.name, quote }) catch common.oom();
    }
};

/// First the directories as submenus, then the files. Null if there is nothing.
fn readDirectories(screen: *screens.Screen, title: ?[*:0]const u8, source: *Source) ?*menus.Menu {
    const arena = source.arena.allocator();
    var directories: std.ArrayList(Found) = .empty;
    var files: std.ArrayList(Found) = .empty;
    var hides_extension = false;
    for (source.words.items) |word| {
        if (eql(u8, word, "-noext")) hides_extension = true else find(arena, word, source.command != null, &directories, &files);
    }
    if (directories.items.len == 0 and files.items.len == 0) return null;
    std.mem.sort(Found, directories.items, {}, Found.comesBefore);
    std.mem.sort(Found, files.items, {}, Found.comesBefore);

    const menu = createMenu(screen, title, false);
    for (directories.items) |found| {
        const parameter = std.fmt.allocPrintSentinel(arena, "{s}{s}{s}{s}", .{
            if (hides_extension) "-noext " else "",
            found.path(arena),
            if (source.command != null) " WITH " else "",
            source.command orelse "",
        }, 0) catch common.oom();
        addItem(menu, .{ .title = found.name, .command = "OPEN_MENU", .parameter = parameter }, found.directory);
    }
    for (files.items) |found| {
        const parameter = std.fmt.allocPrintSentinel(arena, "{s}{s}{s}", .{
            source.command orelse "",
            if (source.command != null) " " else "",
            found.path(arena),
        }, 0) catch common.oom();
        const end = if (hides_extension) std.mem.findScalarLast(u8, found.name, '.') orelse 0 else 0;
        const shown = if (end > 0) arena.dupeSentinel(u8, found.name[0..end], 0) catch common.oom() else found.name;
        addItem(menu, .{ .title = shown, .command = "SHEXEC", .parameter = parameter }, found.directory);
    }
    return menu;
}

/// Adds what is in the directory: files that can be read if they are for a command, else
/// those that can be run.
fn find(arena: std.mem.Allocator, directory: [:0]const u8, for_command: bool, directories: *std.ArrayList(Found), files: *std.ArrayList(Found)) void {
    const handle = c.opendir(directory) orelse return;
    defer _ = c.closedir(handle);
    while (@as(?*c.struct_dirent, c.readdir(handle))) |item| {
        const name = span(@as([*:0]const u8, @ptrCast(&item.d_name)));
        if (name[0] == '.') continue;
        const path = std.fmt.allocPrintSentinel(arena, "{s}/{s}", .{ directory, name }, 0) catch common.oom();
        const stat = statOf(path) orelse {
            common.err(@src(), tr("%s:could not stat file \"%s\" in menu directory"), .{ directory.ptr, name.ptr });
            continue;
        };
        const is_package = isDirectory(stat) and name.len > ".themed".len and std.mem.endsWith(u8, name, ".themed");
        const list = if (isDirectory(stat) and !is_package) directory: {
            if (std.c.access(path, std.c.X_OK) != 0) continue;
            break :directory directories;
        } else if (isFile(stat) or is_package) file: {
            // For root, access() says that everything can be run
            const fits = if (for_command)
                std.c.access(path, std.c.R_OK) == 0
            else
                std.c.access(path, std.c.X_OK) == 0 and stat.st_mode & 0o111 != 0;
            if (!fits) continue;
            break :file files;
        } else continue;
        list.append(arena, .{ .directory = directory, .name = arena.dupeSentinel(u8, name, 0) catch common.oom() }) catch common.oom();
    }
}

// Menus as text

/// Null at the end. The line has a command, else it is null after a warning too.
fn readLine(parser: *Parser, at_end: ?[*:0]const u8) ?Line {
    const line = parser.next() orelse {
        if (at_end) |problem| parser.warn(problem, .{});
        return null;
    };
    if (line.command) |command| if (command.len > 0) return line;
    parser.warn(tr("missing command in menu config"), .{});
    line.deinit();
    return null;
}

fn has(line: Line, command: []const u8) bool {
    return std.ascii.eqlIgnoreCase(line.command.?, command);
}

fn readTextFile(screen: *screens.Screen, path: [*:0]const u8) ?*menus.Menu {
    const file = c.fopen(path, "rb") orelse {
        common.err(@src(), tr("could not open menu file \"%s\": %s"), .{ path, c.strerror(std.c._errno().*) });
        return null;
    };
    defer _ = c.fclose(file);
    return readText(screen, path, file);
}

fn readText(screen: *screens.Screen, name: [*:0]const u8, file: *c.FILE) ?*menus.Menu {
    const parser: *Parser = .create(span(name), @ptrCast(file), c.DEF_CONFIG_PATHS);
    defer parser.destroy();
    registerMacros(parser);

    const line = readLine(parser, null) orelse return null;
    defer line.deinit();
    if (!has(line, "MENU")) {
        parser.warn(tr("invalid menu, no menu title given"), .{});
        return null;
    }
    const menu = createMenu(screen, line.title, true);
    if (readItems(menu, parser)) return menu;
    menus.wMenuDestroy(menu, c.True);
    return null;
}

/// Up to the END of this menu. False after a warning if it has none.
fn readItems(menu: *menus.Menu, parser: *Parser) bool {
    while (readLine(parser, tr("syntax error in menu file: END declaration missing"))) |line| {
        defer line.deinit();
        if (has(line, "END")) return true;
        if (has(line, "MENU")) {
            const submenu = createMenu(screenOf(menu), line.title, false);
            if (readItems(submenu, parser)) _ = addSubmenu(menu, line.title, submenu) else menus.wMenuDestroy(submenu, c.True);
        } else addItem(menu, .{
            .title = line.title,
            .shortcut = if (line.shortcut) |shortcut| shortcut.ptr else null,
            .command = line.command.?,
            .parameter = if (line.parameter) |parameter| parameter.ptr else null,
        }, parser.filename());
    }
    return false;
}

fn registerMacros(parser: *Parser) void {
    parser.register("__VERSION__", c.VERSION);
    parser.register("WM_VERSION", "\"" ++ c.VERSION ++ "\"");
    parser.register("DISPLAY", span(display.wOpenDisplayName()));

    var visual: c_int = undefined;
    var class: c_int = undefined;
    colors.wDefaultVisual(&visual, &class);
    registerNumber(parser, "VISUAL", class);

    var width: c_int = undefined;
    var height: c_int = undefined;
    var depth: c_int = undefined;
    display.wGetScreenSize(display.wDefaultScreen(), &width, &height, &depth);
    registerNumber(parser, "DEPTH", depth);
    registerNumber(parser, "SCR_WIDTH", width);
    registerNumber(parser, "SCR_HEIGHT", height);
}

fn registerNumber(parser: *Parser, name: []const u8, value: c_int) void {
    var buffer: [32]u8 = undefined;
    parser.register(name, std.fmt.bufPrint(&buffer, "{d}", .{value}) catch unreachable);
}

// Menus from commands

fn withoutBars(command: [:0]const u8) [:0]const u8 {
    return command[if (std.mem.startsWith(u8, command, "||")) 2 else 1..];
}

fn readTextPipe(screen: *screens.Screen, source: *Source) ?*menus.Menu {
    const command = source.pipe() orelse {
        common.err(@src(), tr("could not open menu file \"%s\": %s"), .{ source.words.items[0].ptr, tr("pipe command is too long") });
        return null;
    };
    // popen() does not set it if there is no memory
    std.c._errno().* = @backingInt(std.c.E.NOMEM);
    const file = c.popen(withoutBars(command), "r") orelse {
        common.err(@src(), tr("could not open menu file \"%s\": %s"), .{ withoutBars(command).ptr, c.strerror(std.c._errno().*) });
        return null;
    };
    defer _ = c.pclose(file);
    return readText(screen, command, file);
}

fn readPlistPipe(screen: *screens.Screen, source: *Source) ?*menus.Menu {
    const command = source.pipe() orelse {
        common.err(@src(), tr("could not open menu file \"%s\": %s"), .{ source.words.items[0].ptr, tr("pipe command for PropertyList is too long") });
        return null;
    };
    const definition = proplist.readPipe(withoutBars(command)) orelse return null;
    defer definition.release();
    return createFrom(screen, definition);
}

// Menus as property lists

fn readPlistFile(screen: *screens.Screen, path: [*:0]const u8) ?*menus.Menu {
    const definition = proplist.readFile(span(path)) orelse return null;
    defer definition.release();
    return createFrom(screen, definition);
}

/// Null after a warning if there is something wrong, or if the definition is the name of a
/// file that did not change.
fn createFrom(screen: *screens.Screen, definition: *const PropList) ?*menus.Menu {
    if (definition.text()) |name| return createFromFile(screen, name);
    const items = definition.items() orelse {
        warnAboutFormat(definition);
        return null;
    };
    if (items.len == 0) return null;
    const title = items[0].text() orelse {
        warnAboutFormat(items[0]);
        return null;
    };
    const menu = createMenu(screen, title, false);
    for (items[1..]) |description| {
        if (isSubmenu(description)) {
            const submenu = createFrom(screen, description) orelse continue;
            _ = addSubmenu(menu, submenu.frame.*.title, submenu);
        } else if (itemFrom(description)) |item| {
            addItem(menu, item, "WMRootMenu");
        } else warnAboutFormat(description);
    }
    return menu;
}

/// Its first entry is an array, too.
fn isSubmenu(description: *const PropList) bool {
    const items = description.items() orelse return false;
    return items.len > 1 and items[1].items() != null;
}

/// Null if it is not a title, perhaps SHORTCUT and a shortcut, a command and perhaps a
/// parameter.
fn itemFrom(description: *const PropList) ?Item {
    const title = description.textAt(0) orelse return null;
    const second = description.textAt(1) orelse return null;
    if (!eql(u8, second, "SHORTCUT"))
        return .{ .title = title, .command = second, .parameter = ptrOf(description.textAt(2)) };
    return .{
        .title = title,
        .shortcut = description.textAt(2) orelse return null,
        .command = description.textAt(3) orelse return null,
        .parameter = ptrOf(description.textAt(4)),
    };
}

fn ptrOf(text: ?[:0]const u8) ?[*:0]const u8 {
    return (text orelse return null).ptr;
}

fn warnAboutFormat(item: *const PropList) void {
    const text = item.describe(false);
    defer gpa.free(text);
    common.warning(@src(), tr("%s:format error in root menu configuration \"%s\""), .{ "WMRootMenu", text.ptr });
}

/// The file has a property list or text.
fn createFromFile(screen: *screens.Screen, name_in_menu: [:0]const u8) ?*menus.Menu {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const name = expanded(arena, name_in_menu);

    var is_default = false;
    const path = translated(arena, name) orelse found: {
        const path = base.files.find(c.DEF_CONFIG_PATHS, name) orelse default: {
            is_default = true;
            break :default base.files.find(c.DEF_CONFIG_PATHS, c.DEF_MENU_FILE) orelse {
                common.err(@src(), tr("could not find menu file \"%s\" referenced in WMRootMenu"), .{name.ptr});
                return null;
            };
        };
        defer common.gpa.free(path);
        break :found arena.dupeSentinel(u8, path, 0) catch common.oom();
    };
    const stat = statOf(path) orelse {
        common.err(@src(), tr("could not access menu \"%s\" referenced in WMRootMenu"), .{path.ptr});
        return null;
    };
    const timestamp = @max(modified(stat), global.domain.root_menu.*.timestamp);
    if (@as(?*menus.Menu, screen.root_menu)) |old| if (timestamp <= old.timestamp) return null;
    if (is_default)
        common.warning(@src(), tr("using default menu file \"%s\" as the menu referenced in WMRootMenu could not be found "), .{path.ptr});

    const menu = readFile(screen, path) orelse return null;
    menu.timestamp = timestamp;
    return menu;
}

fn readFile(screen: *screens.Screen, path: [*:0]const u8) ?*menus.Menu {
    const definition = proplist.readFile(span(path)) orelse return readTextFile(screen, path);
    defer definition.release();
    const static = struct {
        /// That we are reading, each named in the one before.
        var files: usize = 0;
    };
    if (static.files == max_files) {
        common.warning(@src(), tr("too many menu files that only name another one, the last is \"%s\""), .{path});
        return null;
    }
    static.files += 1;
    defer static.files -= 1;
    return createFrom(screen, definition);
}

// The root menu

/// As the user wants it now. Null if the one that we have is up to date, or after a warning.
fn createRootMenu(screen: *screens.Screen) ?*menus.Menu {
    const domain = global.domain.root_menu;
    const definition = plist.of(domain.*.dictionary) orelse return null;
    if (definition.items() == null) return createFrom(screen, definition);
    if (@as(?*menus.Menu, screen.root_menu)) |old| if (old.timestamp == domain.*.timestamp) return null;
    const menu = createFrom(screen, definition) orelse return null;
    menu.timestamp = domain.*.timestamp;
    return menu;
}

fn replaceRootMenu(screen: *screens.Screen, menu: *menus.Menu) void {
    if (@as(?*menus.Menu, screen.root_menu)) |old| menus.wMenuDestroy(old, c.True);
    screen.root_menu = menu;
}

fn resetFlags(screen: *screens.Screen) void {
    screen.flags.root_menu_changed_shortcuts = false;
    screen.flags.added_workspace_menu = false;
    screen.flags.added_windows_menu = false;
}

/// The user may have changed WMRootMenu. The caller has to call rebuildTree().
pub fn wRootMenuReparse(screen: *screens.Screen) void {
    if (global.domain.root_menu.*.dictionary == null) return;
    resetFlags(screen);
    if (createRootMenu(screen)) |menu| replaceRootMenu(screen, menu);
    if (screen.flags.root_menu_changed_shortcuts) bindAgain(screen);
}

/// Closes it if it is open, or moves it here if it was torn off.
pub fn OpenRootMenu(screen: *screens.Screen, x: c_int, y: c_int, keyboard: c_int) void {
    resetFlags(screen);
    if (@as(?*menus.Menu, screen.root_menu)) |menu| if (menu.flags.mapped) {
        if (!menu.flags.buttoned) {
            menus.wMenuUnmap(menu);
            return;
        }
        stacking.wRaiseFrame(menu.frame.*.core);
        if (keyboard != 0) menus.wMenuMapAt(menu, 0, 0, c.True) else menus.wMenuMapAt(menu.brother, x - halfWidth(menu), y, c.False);
        return;
    };

    if (createRootMenu(screen)) |menu| {
        replaceRootMenu(screen, menu);
    } else if (screen.root_menu == null) {
        _ = dialogs.wMessageDialog(
            screen,
            tr("Error"),
            tr("The applications menu could not be loaded. Look at the console output for a detailed description of the errors."),
            tr("OK"),
            null,
            null,
        );
        screen.root_menu = createDefaultMenu(screen);
    }

    const menu: *menus.Menu = screen.root_menu;
    if (keyboard != 0 and x == 0 and y == 0) {
        menus.wMenuMapAt(menu, 0, 0, keyboard);
    } else {
        const in_center = keyboard != 0 and x == @divTrunc(screen.scr_width, 2) and y == @divTrunc(screen.scr_height, 2);
        const above: c_int = if (in_center) @divTrunc(menu.frame.*.core.*.height, 2) else 0;
        menus.wMenuMapAt(menu, x - halfWidth(menu), y - above, keyboard);
    }

    if (screen.flags.root_menu_changed_shortcuts) {
        settingshortcuts.rebuildTree();
        bindAgain(screen);
    }
}

fn halfWidth(menu: *const menus.Menu) c_int {
    return @divTrunc(menu.frame.*.core.*.width, 2);
}

fn createDefaultMenu(screen: *screens.Screen) *menus.Menu {
    const menu: *menus.Menu = menus.wMenuCreate(screen, tr("Commands"), c.True);
    _ = add(menu, "XTerm", execute, @constCast("xterm"));
    _ = add(menu, "rxvt", execute, @constCast("rxvt"));
    _ = add(menu, tr("Restart"), restart, null);
    _ = add(menu, tr("Exit..."), exit, null);
    return menu;
}
