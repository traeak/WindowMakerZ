//! The settings files of the user and those for everybody, and what to do when they change.

const std = @import("std");
const common = @import("common.zig");
const global = @import("global.zig");
const iconpaint = @import("iconpaint.zig");
const icons = @import("icon.zig");
const paths = @import("base").paths;
const plist = @import("plist.zig");
const rootmenu = @import("rootmenu.zig");
const screens = @import("screen.zig");
const proplist = @import("base").proplist;
const settings = @import("settings.zig");
const startup = @import("startup.zig");
const appicons = @import("appicon.zig");
const drawers = @import("drawers.zig");
const windows = @import("window.zig");
const tr = common.tr;
const c = common.c;
const gpa = common.gpa;

/// A file with settings.
pub const Domain = extern struct {
    domain_name: [*c]const u8 = null,
    dictionary: ?*plist.PropList = null,
    path: [*c]const u8 = null,
    /// When the file was changed, in nanoseconds: two changes may be in the same second.
    timestamp: c_longlong = 0,
};

const Plist = proplist.PropList;

var is_prepared = false;

/// The settings of the user go before those for everybody. There may be neither.
pub fn open(name: [:0]const u8, needs_dictionary: bool) *Domain {
    if (!is_prepared) {
        is_prepared = true;
        proplist.case_sensitive = false;
        settings.prepare();
    }

    const domain = gpa.create(Domain) catch common.oom();
    domain.* = .{ .domain_name = name.ptr, .dictionary = null, .path = paths.ofDomain(name).ptr, .timestamp = 0 };
    var own: ?*Plist = null;
    if (modifiedFile(domain.path)) |time| {
        if (readFile(domain)) |list| {
            if (needs_dictionary and !isDictionary(list)) {
                list.release();
                corrupted(domain);
            } else own = list;
            domain.timestamp = time;
        } else unreadable(domain);
    }
    domain.dictionary = plist.forC(together(readShared(name, needs_dictionary), own));
    return domain;
}

fn readFile(domain: *const Domain) ?*Plist {
    return proplist.readFile(std.mem.span(domain.path));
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

fn isDictionary(list: *const Plist) bool {
    return list.value == .dictionary;
}

fn corrupted(domain: *const Domain) void {
    common.warning(@src(), tr("Domain %s (%s) of defaults database is corrupted!"), .{ domain.domain_name, domain.path });
}

fn unreadable(domain: *const Domain) void {
    common.warning(@src(), tr("could not load domain %s from user defaults database"), .{domain.domain_name});
}

fn readShared(name: [*:0]const u8, needs_dictionary: bool) ?*Plist {
    const path = paths.ofGlobalDomain(std.mem.span(name));
    defer gpa.free(path);
    if (modifiedFile(path) == null) return null;
    const shared = proplist.readFile(path) orelse {
        common.warning(@src(), tr("could not load domain %s from global defaults database"), .{name});
        return null;
    };
    if (!needs_dictionary or isDictionary(shared)) return shared;
    common.warning(@src(), tr("Domain %s (%s) of global defaults database is corrupted!"), .{ name, path.ptr });
    shared.release();
    return null;
}

/// Only dictionaries can be put together. Otherwise only the own settings matter.
fn together(maybe_shared: ?*Plist, maybe_own: ?*Plist) ?*Plist {
    const shared = maybe_shared orelse return maybe_own;
    const own = maybe_own orelse return shared;
    if (!isDictionary(shared) or !isDictionary(own)) {
        shared.release();
        return own;
    }
    shared.merge(own, true);
    own.release();
    return shared;
}

/// The administrator can add entries for everybody to the root menu.
pub fn addSharedMenus(domain: *Domain) void {
    const menu = plist.of(domain.dictionary) orelse return;
    if (menu.value != .array) return;
    // The title comes first
    addMenu(menu, c.GLOBAL_PREAMBLE_MENU_FILE, 1);
    addMenu(menu, c.GLOBAL_EPILOGUE_MENU_FILE, null);
}

fn addMenu(menu: *Plist, comptime name: [:0]const u8, position: ?usize) void {
    const shared = proplist.readFile(c.PKGCONFDIR ++ "/" ++ name) orelse return;
    defer shared.release();
    const items = shared.items() orelse {
        common.warning(@src(), tr("invalid global menu file %s"), .{name.ptr});
        return;
    };
    const place = position orelse menu.items().?.len;
    // A menu without a title gets nothing before the end
    if (place > menu.items().?.len) return;
    menu.insert(place, items);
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
    if (readFile(domain)) |list| {
        if (isDictionary(list)) return together(shared, list);
        list.release();
        corrupted(domain);
    } else unreadable(domain);
    if (shared) |list| list.release();
    return null;
}

fn replace(domain: *Domain, dictionary: *Plist) void {
    if (plist.of(domain.dictionary)) |old| old.release();
    domain.dictionary = plist.forC(dictionary);
}

fn checkSettings() void {
    const domain: *Domain = global.domain.wmaker;
    domain.timestamp = changed(domain) orelse return;
    const dictionary = readAgain(domain) orelse return;
    for (0..screenCount()) |i| if (screenAt(i)) |screen| readSettings(screen, dictionary);
    replace(domain, dictionary);
}

/// Only looks at what is new, unless they are read for the first time.
pub fn readSettings(screen: *screens.Screen, dictionary: ?*Plist) void {
    const old = plist.of(global.domain.wmaker.*.dictionary);
    settings.read(screen, dictionary, if (old != dictionary) old else null);
}

fn checkAttributes() void {
    const domain: *Domain = global.domain.window_attr;
    domain.timestamp = changed(domain) orelse return;
    const dictionary = read: {
        // The names of programs are not the same in capitals
        proplist.case_sensitive = true;
        defer proplist.case_sensitive = false;
        break :read readAgain(domain) orelse return;
    };
    replace(domain, dictionary);
    for (0..screenCount()) |i| if (screenAt(i)) |screen| {
        updateIcons(screen);
        // Does nothing if it is the same picture
        screens.create_logo_image(screen);
    };
}

fn updateIcons(screen: *screens.Screen) void {
    var next_icon: ?*appicons.AppIcon = screen.app_icon_list;
    while (next_icon) |icon| : (next_icon = icon.next) {
        _ = icons.wIconChangeImageFile(icon.icon, null);
        iconpaint.wIconPaint(icon.icon);
    }
    if (screen.clip_icon != null) iconpaint.wIconPaint(screen.clip_icon.*.icon);

    var next_drawer: ?*drawers.Chain = screen.drawers;
    while (next_drawer) |drawer| : (next_drawer = drawer.next) iconpaint.wIconPaint(drawer.adrawer.*.icon_array[0].*.icon);

    var next_window: ?*windows.Window = screen.focused_window;
    while (next_window) |window| : (next_window = window.prev) {
        if (window.icon != null and window.flags.miniaturized) _ = icons.wIconChangeImageFile(window.icon, null);
    }
}

fn checkMenu() void {
    const domain: *Domain = global.domain.root_menu;
    domain.timestamp = changed(domain) orelse return;
    if (readFile(domain)) |menu| {
        // A text is the name of a file with the menu
        if (menu.value == .array or menu.value == .string) {
            replace(domain, menu);
            addSharedMenus(domain);
        } else {
            menu.release();
            corrupted(domain);
        }
    } else unreadable(domain);

    // The shortcuts have to work at once
    for (0..screenCount()) |i| if (screenAt(i)) |screen| rootmenu.wRootMenuReparse(screen);
}

fn screenCount() usize {
    return @intCast(global.screen_count);
}

fn screenAt(index: usize) ?*screens.Screen {
    return startup.wScreenWithNumber(@intCast(index));
}
