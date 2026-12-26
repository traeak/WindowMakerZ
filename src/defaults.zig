//! The settings files of the user and those for everybody, and what to do when they change.

const std = @import("std");
const common = @import("common.zig");
const settings = @import("settings.zig");
const tr = common.tr;
const c = common.c;
const gpa = common.gpa;
const Plist = c.WMPropList;
const Domain = c.WDDomain;

var is_prepared = false;

/// The settings of the user go before those for everybody. There may be neither.
pub fn open(name: [:0]const u8, needs_dictionary: bool) *Domain {
    if (!is_prepared) {
        is_prepared = true;
        c.WMPLSetCaseSensitive(c.False);
        settings.prepare();
    }

    const domain = gpa.create(Domain) catch common.oom();
    domain.* = .{ .domain_name = name.ptr, .dictionary = null, .path = c.wdefaultspathfordomain(name.ptr), .timestamp = 0 };
    if (modifiedFile(domain.path)) |time| {
        const own: ?*Plist = c.WMReadPropListFromFile(domain.path);
        if (own) |list| {
            if (needs_dictionary and !isDictionary(list)) {
                c.WMReleasePropList(list);
                corrupted(domain);
            } else domain.dictionary = list;
            domain.timestamp = time;
        } else unreadable(domain);
    }
    domain.dictionary = together(readShared(name, needs_dictionary), domain.dictionary);
    return domain;
}

/// When the file was changed, or nothing if there is none.
fn modifiedFile(path: [*c]const u8) ?c_longlong {
    var info: c.struct_stat = undefined;
    return if (c.stat(path, &info) >= 0) modified(info) else null;
}

/// In nanoseconds.
pub fn modified(info: c.struct_stat) c_longlong {
    return info.st_mtim.tv_sec * std.time.ns_per_s + info.st_mtim.tv_nsec;
}

fn isDictionary(list: *Plist) bool {
    return c.WMIsPLDictionary(list) != 0;
}

fn corrupted(domain: *const Domain) void {
    common.warning(@src(), tr("Domain %s (%s) of defaults database is corrupted!"), .{ domain.domain_name, domain.path });
}

fn unreadable(domain: *const Domain) void {
    common.warning(@src(), tr("could not load domain %s from user defaults database"), .{domain.domain_name});
}

fn readShared(name: [*:0]const u8, needs_dictionary: bool) ?*Plist {
    const path = c.wglobaldefaultspathfordomain(name);
    defer c.wfree(path);
    if (modifiedFile(path) == null) return null;
    const shared: *Plist = c.WMReadPropListFromFile(path) orelse {
        common.warning(@src(), tr("could not load domain %s from global defaults database"), .{name});
        return null;
    };
    if (!needs_dictionary or isDictionary(shared)) return shared;
    common.warning(@src(), tr("Domain %s (%s) of global defaults database is corrupted!"), .{ name, path });
    c.WMReleasePropList(shared);
    return null;
}

/// Only dictionaries can be put together. Otherwise only the own settings matter.
fn together(maybe_shared: ?*Plist, maybe_own: ?*Plist) ?*Plist {
    const shared = maybe_shared orelse return maybe_own;
    const own = maybe_own orelse return shared;
    if (!isDictionary(shared) or !isDictionary(own)) {
        c.WMReleasePropList(shared);
        return own;
    }
    _ = c.WMMergePLDictionaries(shared, own, c.True);
    c.WMReleasePropList(own);
    return shared;
}

/// The administrator can add entries for everybody to the root menu.
pub fn addSharedMenus(domain: *Domain) void {
    const menu: *Plist = domain.dictionary orelse return;
    if (c.WMIsPLArray(menu) == 0) return;
    // The title comes first
    addMenu(menu, c.GLOBAL_PREAMBLE_MENU_FILE, 1);
    addMenu(menu, c.GLOBAL_EPILOGUE_MENU_FILE, null);
}

fn addMenu(menu: *Plist, comptime name: [:0]const u8, position: ?c_int) void {
    const shared: *Plist = c.WMReadPropListFromFile(c.PKGCONFDIR ++ "/" ++ name) orelse return;
    defer c.WMReleasePropList(shared);
    if (c.WMIsPLArray(shared) == 0) {
        common.warning(@src(), tr("invalid global menu file %s"), .{name.ptr});
        return;
    }
    var i: c_int = 0;
    while (i < c.WMGetPropListItemCount(shared)) : (i += 1) {
        const item = c.WMGetFromPLArray(shared, i);
        if (position) |first| c.WMInsertInPLArray(menu, first + i, item) else c.WMAddToPLArray(menu, item);
    }
}

/// Reads the files again that have changed.
pub fn checkFiles() void {
    checkSettings();
    checkAttributes();
    checkMenu();
}

/// The time of a file that is another one than before.
fn changed(domain: *const Domain) ?c_longlong {
    const time = modifiedFile(domain.path) orelse return null;
    return if (time != domain.timestamp) time else null;
}

fn readAgain(domain: *const Domain) ?*Plist {
    const shared = readShared(domain.domain_name, true);
    const own: ?*Plist = c.WMReadPropListFromFile(domain.path);
    if (own) |list| {
        if (isDictionary(list)) return together(shared, list);
        c.WMReleasePropList(list);
        corrupted(domain);
    } else unreadable(domain);
    if (shared) |list| c.WMReleasePropList(list);
    return null;
}

fn replace(domain: *Domain, dictionary: *Plist) void {
    if (domain.dictionary != null) c.WMReleasePropList(domain.dictionary);
    domain.dictionary = dictionary;
}

fn checkSettings() void {
    const domain: *Domain = c.w_global.domain.wmaker;
    domain.timestamp = changed(domain) orelse return;
    const dictionary = readAgain(domain) orelse return;
    for (0..screenCount()) |i| if (screenAt(i)) |screen| readSettings(screen, dictionary);
    replace(domain, dictionary);
}

/// Only looks at what is new, unless they are read for the first time.
pub fn readSettings(screen: *c.WScreen, dictionary: ?*Plist) void {
    const old: ?*Plist = c.w_global.domain.wmaker.*.dictionary;
    settings.read(screen, dictionary, if (old != dictionary) old else null);
}

fn checkAttributes() void {
    const domain: *Domain = c.w_global.domain.window_attr;
    domain.timestamp = changed(domain) orelse return;
    const dictionary = read: {
        // The names of programs are not the same in capitals
        c.WMPLSetCaseSensitive(c.True);
        defer c.WMPLSetCaseSensitive(c.False);
        break :read readAgain(domain) orelse return;
    };
    replace(domain, dictionary);
    for (0..screenCount()) |i| if (screenAt(i)) |screen| {
        updateIcons(screen);
        // Does nothing if it is the same picture
        c.create_logo_image(screen);
    };
}

fn updateIcons(screen: *c.WScreen) void {
    var next_icon: ?*c.WAppIcon = screen.app_icon_list;
    while (next_icon) |icon| : (next_icon = icon.next) {
        _ = c.wIconChangeImageFile(icon.icon, null);
        c.wIconPaint(icon.icon);
    }
    if (screen.clip_icon != null) c.wIconPaint(screen.clip_icon.*.icon);

    var next_drawer: ?*c.WDrawerChain = screen.drawers;
    while (next_drawer) |drawer| : (next_drawer = drawer.next) c.wIconPaint(drawer.adrawer.*.icon_array[0].*.icon);

    var next_window: ?*c.WWindow = screen.focused_window;
    while (next_window) |window| : (next_window = window.prev) {
        if (window.icon != null and window.flags.miniaturized) _ = c.wIconChangeImageFile(window.icon, null);
    }
}

fn checkMenu() void {
    const domain: *Domain = c.w_global.domain.root_menu;
    domain.timestamp = changed(domain) orelse return;
    const own: ?*Plist = c.WMReadPropListFromFile(domain.path);
    if (own) |menu| {
        // A text is the name of a file with the menu
        if (c.WMIsPLArray(menu) != 0 or c.WMIsPLString(menu) != 0) {
            replace(domain, menu);
            addSharedMenus(domain);
        } else {
            c.WMReleasePropList(menu);
            corrupted(domain);
        }
    } else unreadable(domain);

    // The shortcuts have to work at once
    for (0..screenCount()) |i| if (screenAt(i)) |screen| c.wRootMenuReparse(screen);
}

fn screenCount() usize {
    return @intCast(c.w_global.screen_count);
}

fn screenAt(index: usize) ?*c.WScreen {
    return c.wScreenWithNumber(@intCast(index));
}
